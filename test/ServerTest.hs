module ServerTest (tests) where

import Control.Concurrent.STM
import Data.ByteString.Lazy qualified as BL
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Network.HTTP.Types (methodPost)
import Network.Socket (SockAddr (..), tupleToHostAddress)
import Network.Wai (remoteHost, requestHeaders, requestMethod)
import Network.Wai.Test
import Test.Tasty
import Test.Tasty.HUnit

import Redirects
import Server
import Webhook

tests :: TestTree
tests = testGroup "Server"
    [ testCase "redirects a matching request" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $ do
            res <- request (setPath defaultRequest "/s/linux.tar.gz?x=1")
            assertStatus 302 res
            assertHeader "Location" "https://x/v1-linux.tar.gz?x=1" res

    , testCase "answers 404 when nothing matches" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $
            assertStatus 404 =<< request (setPath defaultRequest "/nothing")

    , testCase "lets shared caches keep redirects and 404s for a minute" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $ do
            assertHeader "Cache-Control" "public, max-age=60" =<< request (setPath defaultRequest "/s/linux.tar.gz")
            assertHeader "Cache-Control" "public, max-age=60" =<< request (setPath defaultRequest "/nothing")

    , testCase "a local POST /_refresh rings the doorbell, coalescing repeats" $ do
        (rules, bell) <- setup
        let poke = assertStatus 202 =<< srequest (refresh [] "")
        runSession (poke >> poke) (app secret rules bell)
        rings <- atomically ((,) <$> tryTakeTMVar bell <*> tryTakeTMVar bell)
        rings @?= (Just (), Nothing)

    , testCase "a forwarded POST /_refresh rings the doorbell only when signed" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $
            assertStatus 403 =<< srequest (refresh [forwarded] "Hello, World!")
        atomically (tryTakeTMVar bell) >>= (@?= Nothing)
        flip runSession (app secret rules bell) $
            assertStatus 202 =<< srequest (refresh [forwarded, githubExample] "Hello, World!")
        atomically (tryTakeTMVar bell) >>= (@?= Just ())

    , testCase "refuses a POST /_refresh body over 128 KiB" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $
            assertStatus 413 =<< srequest (refresh [] (BL.replicate (128 * 1024 + 1) 0x20))
        atomically (tryTakeTMVar bell) >>= (@?= Nothing)

    , testCase "accepts a POST /_refresh body of exactly 128 KiB" $ do
        (rules, bell) <- setup
        flip runSession (app secret rules bell) $
            assertStatus 202 =<< srequest (refresh [] (BL.replicate (128 * 1024) 0x20))
    ]
  where
    setup = do
        rules <- newTVarIO (either (error . T.unpack . T.unlines . map describeParseError) id (parseRedirects "/s/* https://x/v1-:splat\n"))
        bell <- newEmptyTMVarIO
        pure (rules, bell)
    secret = fromJust (parseWebhookSecret "It's a Secret to Everybody")
    refresh headers = SRequest $ setPath defaultRequest
        { requestMethod = methodPost
        , remoteHost = SockAddrInet 0 (tupleToHostAddress (127, 0, 0, 1))
        , requestHeaders = headers
        } "/_refresh"
    forwarded = ("X-Forwarded-For", "203.0.113.7")
    githubExample = ("X-Hub-Signature-256", "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17")
