module RedirectsTest (tests) where

import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO qualified as T
import Test.Tasty
import Test.Tasty.HUnit

import Redirects

-- | Parse rules that the test itself asserts are valid.
rules :: [Text] -> [Rule]
rules ls = either (error . T.unpack . T.unlines . map describeParseError) id (parseRedirects (T.unlines ls))

tests :: TestTree
tests = testGroup "Redirects"
    [ testGroup "parseRedirects"
        [ testCase "accepts the committed _redirects file" $ do
            contents <- T.readFile "_redirects"
            fmap length (parseRedirects contents) @?= Right 4

        , testCase "skips blank lines and comments" $
            fmap length (parseRedirects "\n# a comment\n  \n/a https://x/a\n") @?= Right 1

        , testCase "rejects a line without exactly two or three fields" $
            parseRedirects "/a https://x/a\n/b\n" @?= Left [ParseError 2 (WrongFieldCount 1)]

        , testCase "reports every bad line, not just the first" $
            parseRedirects "/a\n/b https://x/b\n/c https://x/c 200\n"
                @?= Left [ParseError 1 (WrongFieldCount 1), ParseError 3 (UnsupportedStatus "200")]

        , testCase "rejects a relative source" $
            parseRedirects "a https://x/a" @?= Left [ParseError 1 SourceNotAbsolute]

        , testCase "rejects more than one wildcard" $
            parseRedirects "/a/*/b/* https://x/:splat" @?= Left [ParseError 1 MultipleWildcards]

        , testCase "rejects a placeholder defined twice" $
            parseRedirects "/:a/:a https://x/:a" @?= Left [ParseError 1 (DuplicatePlaceholder "a")]

        , testCase "rejects a target placeholder the source does not define" $ do
            parseRedirects "/a https://x/:splat" @?= Left [ParseError 1 (UndefinedPlaceholder "splat")]
            parseRedirects "/s/* https://x/:splatter" @?= Left [ParseError 1 (UndefinedPlaceholder "splatter")]

        , testCase "rejects a target with its own query string" $
            parseRedirects "/a https://x/?q=1" @?= Left [ParseError 1 QueryInTarget]

        , testCase "rejects statuses that are not redirects" $
            parseRedirects "/a https://x/ 200" @?= Left [ParseError 1 (UnsupportedStatus "200")]
        ]

    , testGroup "resolve"
        [ testCase "redirects an exact path with 302 by default" $
            resolve (rules ["/a https://x/a"]) "/a" "" @?= Just (Redirect 302 "https://x/a")

        , testCase "uses an explicit status" $
            resolve (rules ["/a https://x/a 301"]) "/a" "" @?= Just (Redirect 301 "https://x/a")

        , testCase "matches an exact path only exactly" $ do
            let rs = rules ["/a https://x/a"]
            resolve rs "/a/" "" @?= Nothing
            resolve rs "/A" "" @?= Nothing
            resolve rs "/ab" "" @?= Nothing

        , testCase "substitutes the wildcard's match, verbatim, for :splat" $ do
            let rs = rules ["/s/* https://x/v1-:splat"]
            resolve rs "/s/linux.tar.gz" "" @?= Just (Redirect 302 "https://x/v1-linux.tar.gz")
            resolve rs "/s/a%20b/c" "" @?= Just (Redirect 302 "https://x/v1-a%20b/c")
            resolve rs "/s/" "" @?= Just (Redirect 302 "https://x/v1-")
            resolve rs "/s" "" @?= Nothing

        , testCase "matches a wildcard anywhere in the source, greedily" $ do
            let rs = rules ["/a/*/end https://x/:splat"]
            resolve rs "/a/b/c/end" "" @?= Just (Redirect 302 "https://x/b/c")
            resolve rs "/a/x/end/y/end" "" @?= Just (Redirect 302 "https://x/x/end/y")

        , testCase "substitutes a placeholder's match, which is one or more characters other than /" $ do
            let rs = rules ["/movies/:title /media/:title"]
            resolve rs "/movies/jaws" "" @?= Just (Redirect 302 "/media/jaws")
            resolve rs "/movies/jaws/2" "" @?= Nothing
            resolve rs "/movies/" "" @?= Nothing

        , testCase "starts a placeholder at any colon followed by a letter" $ do
            resolve (rules ["/v:version/docs https://x/:version"]) "/v1.2/docs" ""
                @?= Just (Redirect 302 "https://x/1.2")
            resolve (rules ["/a:1 https://x/"]) "/a:1" "" @?= Just (Redirect 302 "https://x/")

        , testCase "combines placeholders with a wildcard" $
            resolve (rules ["/:lang/docs/* https://x/:splat/:lang"]) "/en/docs/a/b" ""
                @?= Just (Redirect 302 "https://x/a/b/en")

        , testCase "applies the first matching rule" $ do
            resolve (rules ["/s/a https://x/exact", "/s/* https://x/:splat"]) "/s/a" ""
                @?= Just (Redirect 302 "https://x/exact")
            resolve (rules ["/s/* https://x/:splat", "/s/a https://x/exact"]) "/s/a" ""
                @?= Just (Redirect 302 "https://x/a")

        , testCase "passes the query string through" $
            resolve (rules ["/ https://x/get.sh"]) "/" "?a=b" @?= Just (Redirect 302 "https://x/get.sh?a=b")
        ]
    ]
