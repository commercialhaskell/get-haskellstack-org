-- | Keeping the served rules in step with the @_redirects@ file on GitHub.
module Refresh
    ( Loaded (..)
    , loadInitial
    , refreshOnDoorbell
    ) where

import Control.Concurrent.STM
import Control.Exception (displayException, try)
import Control.Monad (forever)
import Data.Aeson (Value, object, (.=))
import Data.Aeson qualified as Aeson
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as BL
import Data.IORef
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import GHC.Clock (getMonotonicTime)
import Network.HTTP.Client

import GitRefs
import Redirects

-- | A parsed @_redirects@ and the commit it was read from.
data Loaded = Loaded
    { commit :: CommitSha
    , rules :: [Rule]
    }

-- | Why a refresh left the rules as they were.
data Failure
    = FetchFailed HttpException
    | RefsInvalid RefsError
    | NotUtf8
    | RedirectsInvalid ParseError

-- | Load the rules at main's current commit, or explain why not.
loadInitial :: Manager -> IO (Either T.Text Loaded)
loadInitial manager = do
    (outcome, event) <- timed (loadIfMoved manager Nothing)
    logEvent (event ["trigger" .= ("startup" :: T.Text)])
    pure $ case outcome of
        Right (Just loaded) -> Right loaded
        Right Nothing -> Left "no rules loaded"
        Left failure -> Left (describeFailure failure)

-- | Each time the doorbell rings, reload the rules if main has moved. A
-- failed reload keeps serving the rules already in force.
refreshOnDoorbell
    :: Manager
    -> TMVar ()
    -- ^ The doorbell; emptied as each refresh starts.
    -> TVar [Rule]
    -- ^ The rules in force.
    -> CommitSha
    -- ^ The commit those rules came from.
    -> IO a
refreshOnDoorbell manager doorbell rulesVar initial = do
    current <- newIORef initial
    forever $ do
        atomically (takeTMVar doorbell)
        previous <- readIORef current
        (outcome, event) <- timed (loadIfMoved manager (Just previous))
        case outcome of
            Right (Just loaded) -> do
                atomically (writeTVar rulesVar loaded.rules)
                writeIORef current loaded.commit
            _ -> pure ()
        logEvent (event ["trigger" .= ("doorbell" :: T.Text), "previous_commit" .= commitShaText previous])

-- | Fetch and parse @_redirects@ at main's commit, unless main is still at
-- the given commit.
loadIfMoved :: Manager -> Maybe CommitSha -> IO (Either Failure (Maybe Loaded))
loadIfMoved manager known = fetching (fetchAdvertisement manager) $ \advertisement ->
    case mainCommit advertisement of
        Left e -> pure (Left (RefsInvalid e))
        Right sha
            | Just sha == known -> pure (Right Nothing)
            | otherwise -> fetching (fetchRedirects manager sha) $ \body ->
                pure $ case T.decodeUtf8' body of
                    Left _ -> Left NotUtf8
                    Right text -> either (Left . RedirectsInvalid) (Right . Just . Loaded sha) (parseRedirects text)
  where
    fetching fetch k = try fetch >>= either (pure . Left . FetchFailed) k

-- | Run a load, and build the log event that reports it.
timed :: IO (Either Failure (Maybe Loaded)) -> IO (Either Failure (Maybe Loaded), [(Aeson.Key, Value)] -> Value)
timed load = do
    start <- getMonotonicTime
    outcome <- load
    end <- getMonotonicTime
    let fields = case outcome of
            Right (Just loaded) ->
                [ "result" .= ("updated" :: T.Text)
                , "commit" .= commitShaText loaded.commit
                , "rules" .= length loaded.rules
                ]
            Right Nothing -> ["result" .= ("unchanged" :: T.Text)]
            Left failure -> ["result" .= ("failed" :: T.Text), "error" .= describeFailure failure]
        common =
            [ "event" .= ("refresh" :: T.Text)
            , "duration_ms" .= (round ((end - start) * 1000) :: Int)
            ]
    pure (outcome, \extra -> object (common <> fields <> extra))

describeFailure :: Failure -> T.Text
describeFailure = \case
    FetchFailed e -> "fetch failed: " <> T.pack (displayException e)
    RefsInvalid MalformedAdvertisement -> "malformed ref advertisement"
    RefsInvalid MainRefMissing -> "no main branch in ref advertisement"
    NotUtf8 -> "_redirects is not UTF-8"
    RedirectsInvalid e -> "_redirects: " <> describeParseError e

-- | Print one JSON log line.
logEvent :: Value -> IO ()
logEvent = BC.putStrLn . BL.toStrict . Aeson.encode

-- | The ref advertisement of this repository, which, unlike its raw file
-- URLs, is never served from a cache.
fetchAdvertisement :: Manager -> IO BS.ByteString
fetchAdvertisement = get "https://github.com/commercialhaskell/get-haskellstack-org.git/info/refs?service=git-upload-pack"

-- | @_redirects@ as of the given commit.
fetchRedirects :: Manager -> CommitSha -> IO BS.ByteString
fetchRedirects manager sha = get
    ("https://raw.githubusercontent.com/commercialhaskell/get-haskellstack-org/" <> T.unpack (commitShaText sha) <> "/_redirects")
    manager

-- | The body of a successful GET.
get :: String -> Manager -> IO BS.ByteString
get url manager = do
    req <- parseUrlThrow url
    let req' = req { requestHeaders = [("User-Agent", "get-haskellstack-org")] }
    BL.toStrict . responseBody <$> httpLbs req' manager
