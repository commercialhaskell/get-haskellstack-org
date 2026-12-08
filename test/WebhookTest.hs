module WebhookTest (tests) where

import Data.Maybe (fromJust)
import Network.Socket (SockAddr (..), tupleToHostAddress, tupleToHostAddress6)
import Test.Tasty
import Test.Tasty.HUnit

import Webhook

tests :: TestTree
tests = testGroup "Webhook"
    [ testGroup "authorizeRefresh"
        [ testCase "lets a direct loopback request through unsigned" $
            authorizeRefresh secret Loopback [] "" @?= Local

        , testCase "requires a signature on a forwarded loopback request" $
            authorizeRefresh secret Loopback [forwarded] body @?= MissingSignature

        , testCase "requires a signature from a remote peer" $
            authorizeRefresh secret Remote [] body @?= MissingSignature

        , testCase "accepts GitHub's documented example signature" $
            authorizeRefresh secret Loopback [forwarded, signature githubExample] body @?= Signed

        , testCase "refuses a signature of a different body" $
            authorizeRefresh secret Loopback [forwarded, signature githubExample] "Hello, World?" @?= BadSignature

        , testCase "refuses a malformed signature header" $ do
            authorizeRefresh secret Remote [signature "757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"] body
                @?= BadSignature
            authorizeRefresh secret Remote [signature "sha256=not-hex"] body @?= BadSignature
        ]

    , testCase "peerOf counts only loopback addresses as loopback" $ do
        let v4 a b c d = SockAddrInet 443 (tupleToHostAddress (a, b, c, d))
            v6 t = SockAddrInet6 443 0 (tupleToHostAddress6 t) 0
        map peerOf
            [ v4 127 0 0 1
            , v4 127 1 2 3
            , v6 (0, 0, 0, 0, 0, 0, 0, 1)
            , v6 (0, 0, 0, 0, 0, 0xffff, 0x7f00, 0x0001)
            , v4 10 0 0 1
            , v4 0 0 0 0
            , v6 (0, 0, 0, 0, 0, 0, 0, 2)
            , v6 (0, 0, 0, 0, 0, 0xffff, 0x0a00, 0x0001)
            , SockAddrUnix "/run/socket"
            ]
            @?= replicate 4 Loopback <> replicate 5 Remote

    , testGroup "parseWebhookSecret"
        [ testCase "strips exactly one trailing newline" $
            fmap (\s -> authorizeRefresh s Remote [signature githubExample] body) (parseWebhookSecret "It's a Secret to Everybody\n")
                @?= Just Signed

        , testCase "keeps a second trailing newline as part of the secret" $
            fmap (\s -> authorizeRefresh s Remote [signature githubExample] body) (parseWebhookSecret "It's a Secret to Everybody\n\n")
                @?= Just BadSignature

        , testCase "rejects an empty secret" $ do
            fmap (const ()) (parseWebhookSecret "") @?= Nothing
            fmap (const ()) (parseWebhookSecret "\n") @?= Nothing
        ]
    ]
  where
    secret = fromJust (parseWebhookSecret "It's a Secret to Everybody")
    body = "Hello, World!"
    -- From GitHub's "Validating webhook deliveries" docs; checked with
    -- @printf 'Hello, World!' | openssl dgst -sha256 -hmac "It's a Secret to Everybody"@.
    githubExample = "sha256=757107ea0eb2509fc211221cce984b8a37570b6d7586c22c46f4379c8b043e17"
    forwarded = ("X-Forwarded-For", "203.0.113.7")
    signature s = ("X-Hub-Signature-256", s)
