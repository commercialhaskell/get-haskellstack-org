module GitRefsTest (tests) where

import Data.ByteString qualified as BS
import Test.Tasty
import Test.Tasty.HUnit

import GitRefs

tests :: TestTree
tests = testGroup "GitRefs"
    [ testCase "finds main in GitHub's ref advertisement" $ do
        advertisement <- BS.readFile "test/fixtures/info-refs"
        fmap commitShaText (mainCommit advertisement) @?= Right "c31b26d4964122c75646e40e27542de79b0acbc5"

    , testCase "reports a missing main branch" $
        mainCommit (pkt "# service=git-upload-pack\n" <> "0000" <> pkt (sha <> " refs/heads/other\n") <> "0000")
            @?= Left MainRefMissing

    , testCase "rejects a truncated advertisement" $
        mainCommit "003dc31b26d49641" @?= Left MalformedAdvertisement
    ]
  where
    sha = "c31b26d4964122c75646e40e27542de79b0acbc5"
    pkt payload = hex4 (BS.length payload + 4) <> payload
    hex4 n = BS.pack [hexDigit (n `div` 16 ^ i `mod` 16) | i <- [3, 2, 1, 0 :: Int]]
    hexDigit d = BS.index "0123456789abcdef" d
