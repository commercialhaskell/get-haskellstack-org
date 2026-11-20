-- | get.haskellstack.org: serve the redirects in a GitHub repository's
-- @_redirects@ on 127.0.0.1, at the port given by @PORT@, with the webhook
-- secret read from the systemd credential @webhook-secret@.
-- @REDIRECTS_REPOSITORY@ and @REDIRECTS_REF@ choose the repository and ref,
-- by default this repository's @main@.
module Main (main) where

import Control.Concurrent.Async (link, withAsync)
import Control.Concurrent.STM
import Control.Exception (IOException, displayException, try)
import Data.ByteString qualified as BS
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Text.Read qualified as T
import Network.HTTP.Client.TLS (newTlsManager)
import Network.Wai.Handler.Warp qualified as Warp
import System.Environment (lookupEnv)
import System.Exit (exitFailure)
import System.IO

import GitRefs
import Refresh
import Server
import Source
import Webhook

main :: IO ()
main = do
    hSetBuffering stdout LineBuffering
    port <- lookupEnv "PORT" >>= \case
        Just s | Right (n, "") <- T.decimal (T.pack s) -> pure n
        _ -> die "PORT must be set to a port number"
    secret <- lookupEnv "CREDENTIALS_DIRECTORY" >>= \case
        Nothing -> die "CREDENTIALS_DIRECTORY must be set; give the service a webhook-secret credential"
        Just dir -> do
            let path = dir <> "/webhook-secret"
            try @IOException (BS.readFile path) >>= \case
                Left e -> die ("cannot read the webhook secret: " <> displayException e)
                Right contents -> maybe (die (path <> " is empty")) pure (parseWebhookSecret contents)
    repository <- setting "REDIRECTS_REPOSITORY" "commercialhaskell/get-haskellstack-org" parseRepository
        "a GitHub repository as owner/name"
    ref <- setting "REDIRECTS_REF" "refs/heads/main" parseRefName
        "a full ref name, such as refs/heads/main"
    let source = Source { repository, ref }
    manager <- newTlsManager
    loaded <- loadInitial manager source >>= either (die . T.unpack) pure
    rules <- newTVarIO loaded.rules
    doorbell <- newEmptyTMVarIO
    withAsync (refreshOnDoorbell manager source doorbell rules loaded.commit) $ \refresher -> do
        link refresher
        let settings = Warp.setHost "127.0.0.1" (Warp.setPort port Warp.defaultSettings)
        Warp.runSettings settings (app secret rules doorbell)
  where
    die msg = T.hPutStrLn stderr (T.pack msg) >> exitFailure
    -- An environment variable's value, or the default when it is unset.
    setting var def parse what = do
        value <- maybe def T.pack <$> lookupEnv var
        maybe (die (var <> " must be " <> what)) pure (parse value)
