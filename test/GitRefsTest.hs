module GitRefsTest (tests) where

import Data.ByteString qualified as BS
import Data.Maybe (fromJust)
import Test.Tasty
import Test.Tasty.HUnit

import GitRefs

tests :: TestTree
tests = testGroup "GitRefs"
    [ testCase "finds refs in GitHub's ref advertisement" $ do
        advertisement <- BS.readFile "test/fixtures/info-refs"
        fmap (.hex) (refCommit (ref "refs/heads/main") advertisement)
            @?= Right "c31b26d4964122c75646e40e27542de79b0acbc5"
        fmap (.hex) (refCommit (ref "refs/pull/1/head") advertisement)
            @?= Right "14d045835fd7a4d78cc8c418b21cf3fe08b652ef"

    , testCase "follows an annotated tag to its commit" $
        fmap (.hex) (refCommit (ref "refs/tags/v1") (advertise [(tagObject, "refs/tags/v1"), (sha, "refs/tags/v1^{}")]))
            @?= Right "c31b26d4964122c75646e40e27542de79b0acbc5"

    , testCase "reports a missing ref" $
        refCommit (ref "refs/heads/main") (advertise [(sha, "refs/heads/other")]) @?= Left RefMissing

    , testCase "rejects a truncated advertisement" $
        refCommit (ref "refs/heads/main") "003dc31b26d49641" @?= Left MalformedAdvertisement

    , testCase "accepts only full ref names" $ do
        fmap (.name) (parseRefName "refs/heads/main") @?= Just "refs/heads/main"
        fmap (.name) (parseRefName "main") @?= Nothing
        fmap (.name) (parseRefName "refs/heads/a b") @?= Nothing
    ]
  where
    ref = fromJust . parseRefName
    sha = "c31b26d4964122c75646e40e27542de79b0acbc5"
    tagObject = "0123456789abcdef0123456789abcdef01234567"
    advertise refs = pkt "# service=git-upload-pack\n" <> "0000" <> foldMap (\(c, r) -> pkt (c <> " " <> r <> "\n")) refs <> "0000"
    pkt payload = hex4 (BS.length payload + 4) <> payload
    hex4 n = BS.pack [hexDigit (n `div` 16 ^ i `mod` 16) | i <- [3, 2, 1, 0 :: Int]]
    hexDigit d = BS.index "0123456789abcdef" d
