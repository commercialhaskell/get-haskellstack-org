-- | The subset of the Cloudflare Pages @_redirects@ format that
-- get.haskellstack.org uses, and the lookup that serves it.
module Redirects
    ( Rule
    , Redirect (..)
    , ParseError (..)
    , Problem (..)
    , parseRedirects
    , describeParseError
    , resolve
    ) where

import Data.Foldable (asum)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read qualified as T

-- | One line of a @_redirects@ file.
data Rule = Rule
    { source :: Source
    , target :: Text
    -- ^ May contain @:splat@ only when 'source' is a 'Prefix'.
    , status :: Int
    }
    deriving (Eq, Show)

-- | The paths a 'Rule' matches.
data Source
    = Exact Text
    | Prefix Text
    -- ^ A path ending in @*@, stored without the @*@.
    deriving (Eq, Show)

-- | Where, and how, to send a request.
data Redirect = Redirect
    { status :: Int
    , location :: Text
    }
    deriving (Eq, Show)

-- | Why a @_redirects@ file was rejected.
data ParseError = ParseError
    { lineNumber :: Int
    -- ^ 1-based.
    , problem :: Problem
    }
    deriving (Eq, Show)

-- | What is wrong with one line.
data Problem
    = WrongFieldCount Int
    | SourceNotAbsolute
    | MisplacedWildcard
    | UnsupportedPlaceholder Text
    | SplatWithoutWildcard
    | QueryInTarget
    | UnsupportedStatus Text
    deriving (Eq, Show)

-- | Parse a @_redirects@ file, rejecting any feature of the format that this
-- module does not implement, so nothing is silently served differently.
parseRedirects :: Text -> Either ParseError [Rule]
parseRedirects = traverse parseNumbered . filter (isRule . snd) . zip [1 ..] . T.lines
  where
    isRule l = not (T.null (T.strip l) || "#" `T.isPrefixOf` T.stripStart l)
    parseNumbered (n, l) = either (Left . ParseError n) Right (parseRule l)

parseRule :: Text -> Either Problem Rule
parseRule l = case T.words l of
    [from, to] -> rule from to 302
    [from, to, code] -> rule from to =<< parseStatus code
    fields -> Left (WrongFieldCount (length fields))
  where
    rule from to code = do
        src <- parseSource from
        checkTarget src to
        pure (Rule src to code)

parseSource :: Text -> Either Problem Source
parseSource from
    | not ("/" `T.isPrefixOf` from) = Left SourceNotAbsolute
    | Just placeholder <- findPlaceholder from = Left (UnsupportedPlaceholder placeholder)
    | otherwise = case T.breakOn "*" from of
        (path, "") -> Right (Exact path)
        (prefix, "*") -> Right (Prefix prefix)
        _ -> Left MisplacedWildcard
  where
    findPlaceholder = asum . map isPlaceholder . T.splitOn "/"
    isPlaceholder seg
        | ":" `T.isPrefixOf` seg = Just seg
        | otherwise = Nothing

checkTarget :: Source -> Text -> Either Problem ()
checkTarget src to
    | "?" `T.isInfixOf` to = Left QueryInTarget
    | Exact _ <- src, splat `T.isInfixOf` to = Left SplatWithoutWildcard
    | otherwise = Right ()

parseStatus :: Text -> Either Problem Int
parseStatus code = case T.decimal code of
    Right (n, "") | n `elem` [301, 302, 303, 307, 308] -> Right n
    _ -> Left (UnsupportedStatus code)

splat :: Text
splat = ":splat"

-- | A one-line, human-readable account of a 'ParseError'.
describeParseError :: ParseError -> Text
describeParseError e = "line " <> T.pack (show e.lineNumber) <> ": " <> describe e.problem
  where
    describe = \case
        WrongFieldCount n -> "expected 2 or 3 fields, found " <> T.pack (show n)
        SourceNotAbsolute -> "source path must start with /"
        MisplacedWildcard -> "* is only supported at the end of the source path"
        UnsupportedPlaceholder p -> "placeholders like " <> p <> " are not supported"
        SplatWithoutWildcard -> ":splat in the target needs a * in the source"
        QueryInTarget -> "the target may not have a query string"
        UnsupportedStatus s -> "status must be one of 301, 302, 303, 307, 308; found " <> s

-- | Apply the first rule that matches a request.
resolve
    :: [Rule]
    -> Text
    -- ^ The request's raw (still percent-encoded) path.
    -> Text
    -- ^ The request's raw query string, with its leading @?@, or empty;
    -- appended to the location.
    -> Maybe Redirect
resolve rs path query = asum (map apply rs)
  where
    apply r = case r.source of
        Exact p
            | p == path -> Just (Redirect r.status (r.target <> query))
        Prefix p
            | Just rest <- T.stripPrefix p path ->
                Just (Redirect r.status (T.replace splat rest r.target <> query))
        _ -> Nothing
