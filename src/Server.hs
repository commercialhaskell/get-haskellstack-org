-- | The HTTP face of get.haskellstack.org.
module Server (app) where

import Control.Concurrent.STM
import Control.Monad (void)
import Data.Text.Encoding qualified as T
import Network.HTTP.Types
import Network.Wai

import Redirects

-- | Redirect every request by the current rules, except @POST /_refresh@,
-- which asks for the rules to be reloaded.
app
    :: TVar [Rule]
    -- ^ The rules in force.
    -> TMVar ()
    -- ^ Full while a reload is pending.
    -> Application
app rules doorbell req respond
    | requestMethod req == methodPost, rawPathInfo req == "/_refresh" = do
        atomically (void (tryPutTMVar doorbell ()))
        respond (responseLBS status202 [] "")
    | otherwise = do
        rs <- readTVarIO rules
        let target = do
                path <- either (const Nothing) Just (T.decodeUtf8' (rawPathInfo req))
                query <- either (const Nothing) Just (T.decodeUtf8' (rawQueryString req))
                resolve rs path query
        respond $ case target of
            Just r -> responseLBS (toEnum r.status) [(hLocation, T.encodeUtf8 r.location)] ""
            Nothing -> responseLBS status404 [] ""
