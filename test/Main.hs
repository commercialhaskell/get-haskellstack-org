module Main (main) where

import Test.Tasty

import GitRefsTest qualified
import RedirectsTest qualified
import ServerTest qualified
import WebhookTest qualified

main :: IO ()
main = defaultMain $ testGroup "get-haskellstack-org"
    [ GitRefsTest.tests
    , RedirectsTest.tests
    , ServerTest.tests
    , WebhookTest.tests
    ]
