-- | The HTTP face of get.haskellstack.org.
module Server (app) where

import Control.Concurrent.STM
import Control.Monad (void)
import Data.ByteString qualified as BS
import Data.Text.Encoding qualified as T
import Network.HTTP.Types
import Network.Wai

import Redirects
import Webhook

-- | Redirect every request by the current rules, except @POST /_refresh@,
-- which asks for the rules to be reloaded.
app
    :: WebhookSecret
    -- ^ The key webhook deliveries are signed with.
    -> TVar [Rule]
    -- ^ The rules in force.
    -> TMVar ()
    -- ^ Full while a reload is pending.
    -> Application
app secret rules doorbell req respond
    | requestMethod req == methodPost, rawPathInfo req == "/_refresh" = do
        body <- bodyUpTo maxRefreshBody req
        respond =<< case body of
            Nothing -> pure (responseLBS status413 [] "")
            Just b -> case authorizeRefresh secret (peerOf (remoteHost req)) (requestHeaders req) b of
                Local -> ring
                Signed -> ring
                MissingSignature -> pure (responseLBS status403 [] "")
                BadSignature -> pure (responseLBS status403 [] "")
    | otherwise = do
        rs <- readTVarIO rules
        let target = do
                path <- either (const Nothing) Just (T.decodeUtf8' (rawPathInfo req))
                query <- either (const Nothing) Just (T.decodeUtf8' (rawQueryString req))
                resolve rs path query
        respond $ case target of
            Just r -> responseLBS (toEnum r.status) [cacheable, (hLocation, T.encodeUtf8 r.location)] ""
            Nothing -> responseLBS status404 [cacheable] ""
  where
    -- A changed rule reaches clients behind Cloudflare within a minute.
    cacheable = (hCacheControl, "public, max-age=60")
    ring = do
        atomically (void (tryPutTMVar doorbell ()))
        pure (responseLBS status202 [] "")

-- | The largest refresh body read: about ten times a push delivery to this
-- repository, which is around 11 KB.
maxRefreshBody :: Int
maxRefreshBody = 128 * 1024

-- | A request's body, or 'Nothing' once it runs past the given number of
-- bytes.
bodyUpTo :: Int -> Request -> IO (Maybe BS.ByteString)
bodyUpTo limit req = go 0 []
  where
    go size chunks = getRequestBodyChunk req >>= \chunk -> next (size + BS.length chunk) chunk chunks
    next size chunk chunks
        | BS.null chunk = pure (Just (BS.concat (reverse chunks)))
        | size > limit = pure Nothing
        | otherwise = go size (chunk : chunks)
