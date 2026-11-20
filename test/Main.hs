module Main (main) where

import Test.Tasty

import RedirectsTest qualified

main :: IO ()
main = defaultMain $ testGroup "get-haskellstack-org"
    [ RedirectsTest.tests
    ]
