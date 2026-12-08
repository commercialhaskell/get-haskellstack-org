-- | Deciding whether a @POST /_refresh@ may ring the doorbell: unsigned from
-- the fallback timer on this host, or signed as a GitHub webhook delivery.
module Webhook
    ( WebhookSecret
    , parseWebhookSecret
    , Peer (..)
    , peerOf
    , Authorization (..)
    , authorizeRefresh
    ) where

import Crypto.Hash.Algorithms (SHA256)
import Crypto.MAC.HMAC (HMAC, hmac, hmacGetDigest)
import Data.Bits (shiftR)
import Data.ByteArray qualified as BA
import Data.ByteString qualified as BS
import Data.ByteString.Base16 qualified as Base16
import Network.HTTP.Types (RequestHeaders)
import Network.Socket (SockAddr (..), hostAddress6ToTuple, hostAddressToTuple)

-- | The key GitHub signs webhook deliveries with. Deliberately has no 'Show'
-- instance, so it can't end up in a log line.
newtype WebhookSecret = WebhookSecret BS.ByteString

-- | The secret held in a credential file, without the file's one trailing
-- newline; 'Nothing' if it is empty.
parseWebhookSecret :: BS.ByteString -> Maybe WebhookSecret
parseWebhookSecret contents
    | BS.null key = Nothing
    | otherwise = Just (WebhookSecret key)
  where
    key = maybe contents id (BS.stripSuffix "\n" contents)

-- | Where a connection comes from.
data Peer = Loopback | Remote
    deriving (Eq, Show)

-- | Whether an address is a loopback one, IPv4-mapped IPv6 included.
peerOf :: SockAddr -> Peer
peerOf = \case
    SockAddrInet _ host | (127, _, _, _) <- hostAddressToTuple host -> Loopback
    SockAddrInet6 _ _ host _ -> case hostAddress6ToTuple host of
        (0, 0, 0, 0, 0, 0, 0, 1) -> Loopback
        (0, 0, 0, 0, 0, 0xffff, hi, _) | hi `shiftR` 8 == 127 -> Loopback
        _ -> Remote
    _ -> Remote

-- | Whether, and on what grounds, a refresh request is let through.
data Authorization
    = Local
    -- ^ Straight from this host, so no signature is needed.
    | Signed
    | MissingSignature
    | BadSignature
    deriving (Eq, Show)

-- | Authorize a refresh request. It is local when it comes from loopback
-- without an @X-Forwarded-For@ header, which the proxy in front of the server
-- always adds; anything else must carry GitHub's @X-Hub-Signature-256@.
authorizeRefresh
    :: WebhookSecret
    -> Peer
    -- ^ The connection's peer.
    -> RequestHeaders
    -> BS.ByteString
    -- ^ The raw request body.
    -> Authorization
authorizeRefresh (WebhookSecret key) peer headers body
    | peer == Loopback, Nothing <- lookup "X-Forwarded-For" headers = Local
    | otherwise = case lookup "X-Hub-Signature-256" headers of
        Nothing -> MissingSignature
        Just header
            | Just hex <- BS.stripPrefix "sha256=" header
            , Right claimed <- Base16.decode hex
            , BA.constEq claimed expected ->
                Signed
            | otherwise -> BadSignature
  where
    expected = BA.convert (hmacGetDigest (hmac key body :: HMAC SHA256)) :: BS.ByteString
