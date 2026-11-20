module ServerTest (tests) where

import Control.Concurrent.STM
import Data.Text qualified as T
import Network.HTTP.Types (methodPost)
import Network.Wai (requestMethod)
import Network.Wai.Test
import Test.Tasty
import Test.Tasty.HUnit

import Redirects
import Server

tests :: TestTree
tests = testGroup "Server"
    [ testCase "redirects a matching request" $ do
        (rules, bell) <- setup
        flip runSession (app rules bell) $ do
            res <- request (setPath defaultRequest "/s/linux.tar.gz?x=1")
            assertStatus 302 res
            assertHeader "Location" "https://x/v1-linux.tar.gz?x=1" res

    , testCase "answers 404 when nothing matches" $ do
        (rules, bell) <- setup
        flip runSession (app rules bell) $
            assertStatus 404 =<< request (setPath defaultRequest "/nothing")

    , testCase "POST /_refresh rings the doorbell, coalescing repeats" $ do
        (rules, bell) <- setup
        let poke = assertStatus 202 =<< request (setPath defaultRequest { requestMethod = methodPost } "/_refresh")
        runSession (poke >> poke) (app rules bell)
        rings <- atomically ((,) <$> tryTakeTMVar bell <*> tryTakeTMVar bell)
        rings @?= (Just (), Nothing)
    ]
  where
    setup = do
        rules <- newTVarIO (either (error . T.unpack . describeParseError) id (parseRedirects "/s/* https://x/v1-:splat\n"))
        bell <- newEmptyTMVarIO
        pure (rules, bell)
