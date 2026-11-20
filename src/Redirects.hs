-- | The subset of the Cloudflare Pages @_redirects@ format that
-- get.haskellstack.org supports, and the lookup that serves it.
module Redirects
    ( Rule
    , Redirect (..)
    , ParseError (..)
    , Problem (..)
    , parseRedirects
    , describeParseError
    , resolve
    ) where

import Control.Monad (unless, when)
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.Either (partitionEithers)
import Data.Foldable (asum, for_)
import Data.List (find)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read qualified as T

-- | One line of a @_redirects@ file.
data Rule = Rule
    { source :: [Token]
    , target :: [Chunk]
    -- ^ Names only placeholders that 'source' defines.
    , status :: Int
    }
    deriving (Eq, Show)

-- | A piece of a source path.
data Token
    = Exactly Text
    | Placeholder Text
    -- ^ One or more characters other than @/@, bound to this name.
    | Splat
    -- ^ Any characters, bound to the name @splat@.
    deriving (Eq, Show)

-- | A piece of text that may name placeholders.
data Chunk
    = Literal Text
    | Name Text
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
    | MultipleWildcards
    | DuplicatePlaceholder Text
    | UndefinedPlaceholder Text
    | QueryInTarget
    | UnsupportedStatus Text
    deriving (Eq, Show)

-- | Parse a @_redirects@ file, rejecting any feature of the format that this
-- module does not implement, so nothing is silently served differently. A
-- rejection lists every bad line.
parseRedirects :: Text -> Either [ParseError] [Rule]
parseRedirects contents = case partitionEithers (map parseNumbered numbered) of
    ([], rs) -> Right rs
    (errors, _) -> Left errors
  where
    numbered = filter (isRule . snd) (zip [1 ..] (T.lines contents))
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
        dst <- parseTarget (boundNames src) to
        pure (Rule src dst code)

parseSource :: Text -> Either Problem [Token]
parseSource from = do
    unless ("/" `T.isPrefixOf` from) (Left SourceNotAbsolute)
    let tokens = concatMap tokenize (chunks from)
    unless (length (filter (== Splat) tokens) <= 1) (Left MultipleWildcards)
    for_ (duplicate (boundNames tokens)) (Left . DuplicatePlaceholder)
    pure tokens
  where
    tokenize = \case
        Name n -> [Placeholder n]
        Literal t -> filter (/= Exactly "") (interleaveSplats (map Exactly (T.splitOn "*" t)))
    interleaveSplats = \case
        a : rest@(_ : _) -> a : Splat : interleaveSplats rest
        as -> as
    duplicate = \case
        n : ns
            | n `elem` ns -> Just n
            | otherwise -> duplicate ns
        [] -> Nothing

parseTarget :: [Text] -> Text -> Either Problem [Chunk]
parseTarget bound to = do
    when ("?" `T.isInfixOf` to) (Left QueryInTarget)
    let pieces = chunks to
    for_ (find (`notElem` bound) [n | Name n <- pieces]) (Left . UndefinedPlaceholder)
    pure pieces

-- | The placeholder names a source defines.
boundNames :: [Token] -> [Text]
boundNames tokens = [n | Placeholder n <- tokens] <> ["splat" | Splat `elem` tokens]

-- | Split text at its placeholders: a colon, then a letter, then any letters,
-- digits and underscores.
chunks :: Text -> [Chunk]
chunks = merge . go
  where
    go t = case T.breakOn ":" t of
        (before, "") -> [Literal before]
        (before, colonOn) -> case T.uncons afterColon of
            Just (c, _) | isAsciiUpper c || isAsciiLower c ->
                let (name, rest) = T.span isNameChar afterColon
                in Literal before : Name name : go rest
            _ -> Literal (before <> ":") : go afterColon
          where
            afterColon = T.drop 1 colonOn
    isNameChar c = isAsciiUpper c || isAsciiLower c || isDigit c || c == '_'
    merge = \case
        Literal a : Literal b : rest -> merge (Literal (a <> b) : rest)
        Literal "" : rest -> merge rest
        c : rest -> c : merge rest
        [] -> []

parseStatus :: Text -> Either Problem Int
parseStatus code = case T.decimal code of
    Right (n, "") | n `elem` [301, 302, 303, 307, 308] -> Right n
    _ -> Left (UnsupportedStatus code)

-- | A one-line, human-readable account of a 'ParseError'.
describeParseError :: ParseError -> Text
describeParseError e = "line " <> T.pack (show e.lineNumber) <> ": " <> describe e.problem
  where
    describe = \case
        WrongFieldCount n -> "expected 2 or 3 fields, found " <> T.pack (show n)
        SourceNotAbsolute -> "source path must start with /"
        MultipleWildcards -> "the source may have at most one *"
        DuplicatePlaceholder n -> "the source defines :" <> n <> " more than once"
        UndefinedPlaceholder n -> "the target uses :" <> n <> ", which the source does not define"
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
    apply r = do
        bindings <- match r.source path
        let fill = \case
                Literal t -> t
                Name n -> fromMaybe "" (lookup n bindings)
        Just (Redirect r.status (foldMap fill r.target <> query))

-- | The placeholder bindings under which a source matches a whole path,
-- preferring the longest match for each placeholder from the left.
match :: [Token] -> Text -> Maybe [(Text, Text)]
match tokens path = case tokens of
    [] -> if T.null path then Just [] else Nothing
    Exactly t : rest -> T.stripPrefix t path >>= match rest
    Placeholder n : rest -> bindLongest n [1 .. T.length (T.takeWhile (/= '/') path)] rest
    Splat : rest -> bindLongest "splat" [0 .. T.length path] rest
  where
    bindLongest n lengths rest = asum
        [ ((n, bound) :) <$> match rest remainder
        | k <- reverse lengths
        , let (bound, remainder) = T.splitAt k path
        ]
