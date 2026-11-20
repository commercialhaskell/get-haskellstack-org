-- | Reading a branch head out of a git smart-HTTP ref advertisement (the
-- response to @GET \<repo\>.git/info/refs?service=git-upload-pack@).
module GitRefs
    ( CommitSha
    , commitShaText
    , RefsError (..)
    , mainCommit
    ) where

import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.Char (isHexDigit)
import Data.Text (Text)
import Data.Text.Encoding qualified as T
import Numeric (readHex)

-- | A full, 40-hex-digit commit id.
newtype CommitSha = CommitSha Text
    deriving (Eq, Show)

-- | The commit id as hex.
commitShaText :: CommitSha -> Text
commitShaText (CommitSha t) = t

-- | Why no commit could be read from an advertisement.
data RefsError
    = MalformedAdvertisement
    | MainRefMissing
    deriving (Eq, Show)

-- | The commit that @refs/heads/main@ points at.
mainCommit :: BS.ByteString -> Either RefsError CommitSha
mainCommit body = do
    payloads <- pktLines body
    case [sha | Just (sha, "refs/heads/main") <- map refLine payloads] of
        sha : _ -> Right sha
        [] -> Left MainRefMissing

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
