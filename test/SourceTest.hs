module SourceTest (tests) where

import Test.Tasty
import Test.Tasty.HUnit

import Source

tests :: TestTree
tests = testGroup "Source"
    [ testCase "accepts an owner/name repository" $
        fmap (.fullName) (parseRepository "commercialhaskell/get-haskellstack-org")
            @?= Just "commercialhaskell/get-haskellstack-org"

    , testCase "rejects anything else" $
        mapM_ (\r -> fmap (.fullName) (parseRepository r) @?= Nothing)
            ["get-haskellstack-org", "a/b/c", "a/b?c", "a/", "/b", "../b", "a/.."]
    ]
