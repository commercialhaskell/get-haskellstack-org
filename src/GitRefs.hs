-- | Reading the commit a ref points at out of a git smart-HTTP ref
-- advertisement (the response to
-- @GET \<repo\>.git/info/refs?service=git-upload-pack@).
module GitRefs
    ( CommitSha (hex)
    , RefName (name)
    , parseRefName
    , RefsError (..)
    , refCommit
    ) where

import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Char (isHexDigit, isSpace)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Numeric (readHex)

-- | A full, 40-hex-digit commit id.
newtype CommitSha = CommitSha {hex :: Text}
    deriving (Eq, Show)

-- | A full ref name, such as @refs/heads/main@.
newtype RefName = RefName {name :: Text}
    deriving (Eq, Show)

-- | A full ref name: @refs/@, then a name with no whitespace or @^@.
parseRefName :: Text -> Maybe RefName
parseRefName t
    | Just rest <- T.stripPrefix "refs/" t
    , not (T.null rest)
    , not (T.any (\c -> isSpace c || c == '^' || c == '\0') rest) =
        Just (RefName t)
    | otherwise = Nothing

-- | Why no commit could be read from an advertisement.
data RefsError
    = MalformedAdvertisement
    | RefMissing
    deriving (Eq, Show)

-- | The commit a ref points at: for an annotated tag, the commit it tags.
refCommit :: RefName -> BS.ByteString -> Either RefsError CommitSha
refCommit ref body = do
    payloads <- pktLines body
    let lookupRef r = lookup r [(advertised, sha) | Just (sha, advertised) <- map refLine payloads]
        wanted = T.encodeUtf8 ref.name
    case (lookupRef (wanted <> "^{}"), lookupRef wanted) of
        (Just peeled, _) -> Right peeled
        (Nothing, Just sha) -> Right sha
        (Nothing, Nothing) -> Left RefMissing

-- | The payloads of a sequence of pkt-lines, dropping flush packets.
pktLines :: BS.ByteString -> Either RefsError [BS.ByteString]
pktLines bs
    | BS.null bs = Right []
    | otherwise = case readHex (BC.unpack lenField) of
        [(0, "")] -> pktLines rest
        [(n, "")] | n >= 4, BS.length rest >= n - 4 ->
            let (payload, rest') = BS.splitAt (n - 4) rest
            in (payload :) <$> pktLines rest'
        _ -> Left MalformedAdvertisement
  where
    (lenField, rest) = BS.splitAt 4 bs

-- | A @\<sha\> \<refname\>@ line, ignoring the capabilities that follow a NUL
-- on the first one.
refLine :: BS.ByteString -> Maybe (CommitSha, BS.ByteString)
refLine payload = case BC.words (BC.takeWhile (/= '\0') payload) of
    [sha, ref] | BS.length sha == 40, BC.all isHexDigit sha ->
        Just (CommitSha (T.decodeLatin1 sha), ref)
    _ -> Nothing
