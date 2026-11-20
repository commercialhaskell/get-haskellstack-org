-- | get.haskellstack.org: serve the redirects in this repository's
-- @_redirects@ on 127.0.0.1, at the port given by @PORT@.
module Main (main) where

import Control.Concurrent.Async (link, withAsync)
import Control.Concurrent.STM
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Data.Text.Read qualified as T
import Network.HTTP.Client.TLS (newTlsManager)
import Network.Wai.Handler.Warp qualified as Warp
import System.Environment (lookupEnv)
import System.Exit (exitFailure)
import System.IO

import Refresh
import Server

main :: IO ()
main = do
    hSetBuffering stdout LineBuffering
    port <- lookupEnv "PORT" >>= \case
        Just s | Right (n, "") <- T.decimal (T.pack s) -> pure n
        _ -> die "PORT must be set to a port number"
    manager <- newTlsManager
    loaded <- loadInitial manager >>= either (die . T.unpack) pure
    rules <- newTVarIO loaded.rules
    doorbell <- newEmptyTMVarIO
    withAsync (refreshOnDoorbell manager doorbell rules loaded.commit) $ \refresher -> do
        link refresher
        let settings = Warp.setHost "127.0.0.1" (Warp.setPort port Warp.defaultSettings)
        Warp.runSettings settings (app rules doorbell)
  where
    die msg = T.hPutStrLn stderr (T.pack msg) >> exitFailure
