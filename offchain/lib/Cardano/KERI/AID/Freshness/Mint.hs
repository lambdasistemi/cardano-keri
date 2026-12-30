{- |
Module      : Cardano.KERI.AID.Freshness.Mint
Description : The attestation minting policy, in Haskell (#731)

The Lean @Action.mint@ and @Action.burn@ (@lean\/CardanoKeri\/Freshness\/Machine.lean@) over witness-signed key-state replies,
clause for clause the Aiken policy @freshness_attestation@ and its library @cardano_keri\/freshness_mint@; generated vectors
pin both. The words are the Lean's: 'MintRefusal' names the refusals of @Action.mint@ the chain decides.

Technical choices (declared on the design page, "The minting policy"):

* D10 The checkpoint is the inline datum, read as a version 2 live-checkpoint datum for the identifier, of the reference input holding
  exactly one unit of the identifier's representative asset (state policy; name from the registry seed and the identifier's
  text). Anything else is the Lean's @checkpointState = none@.
* D11 The replies of a transaction share their facts ('Carried'); each is rebuilt from them and its own parts and its
  Ed25519 signature verified with the key at its position in the checkpoint's witness list. Replies that state different
  facts cannot all verify: the Lean's @disagreeingReplies@ holds by construction (the builder's 'assemble' still names it).
* D12 @replyNotHeld@ is a signature that does not verify or a route that is not the listed witness's text; positions that
  are not strictly increasing are @duplicateWitness@, positions outside the list @unlistedWitness@; @expiredValidity@ is a
  transaction without a finite upper bound (the time half is the ledger's); 'MalformedReply' is no clause of the model.
* D13 The carried facts equal the checkpoint's: @ee.s@ its @sn@, @kt@, @k@, @nt@, @n@ its key material, @b@ and @bt@ its
  witnesses and @toad@. @ee.d@ is not compared. Only unweighted thresholds are rendered.
* D7 Dates are keripy's fixed-width UTC text; the upper bound is rendered once and each reply date compared as bytes; only
  the oldest is parsed, to milliseconds, truncated.
* D14 A mint is exactly one unit of one name, the name of the verified facts; a burn is negative quantities only.
-}
module Cardano.KERI.AID.Freshness.Mint (
    MintRedeemer (..),
    MintRefusal (..),
    chainName,
    mintVerdict,
    UpperBound (..),
    lastInstant,
    Decision (..),
    PolicyRefusal (..),
    transactionVerdict,

    -- * Dates (D7)
    dateText,
    dateMillis,
) where

import Cardano.KERI.AID.Application (
    OutputReference,
    RegistryIdentity (..),
    activeTokenName,
    stateTokenName,
 )
import Cardano.KERI.AID.Checkpoint.Registration (qb64WitnessVerkey, respellHex, thresholdJson)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold)
import Cardano.KERI.AID.Consumer (ObservedOutput (..), inlineDatumBytes)
import Cardano.KERI.AID.Ed25519 (verifyEd25519)
import Cardano.KERI.AID.Freshness (
    Attestation (..),
    Keys (..),
    Position (..),
    PresentedAttestation (..),
    attestationName,
    livePosition,
 )
import Cardano.KERI.AID.Freshness.Reply (Carried (..), ReplyParts (..), rebuildBody)
import Codec.CBOR.Read (deserialiseFromBytes)
import Codec.Serialise (decode)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as BL
import Data.Char (isDigit)
import Data.List (find)
import Data.Maybe (isJust)
import KERI.CESR (qb64Aid)
import PlutusCore.Data (Data (..))
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (fromBuiltinData)

-- | The redeemer of a mint: the registry's seed, the identifier, the facts and the replies.
data MintRedeemer = MintRedeemer
    { rdSeed :: !OutputReference
    , rdAid :: !ByteString
    , rdCarried :: !Carried
    , rdReplies :: ![ReplyParts]
    }
    deriving stock (Eq, Show)

-- | The refusals of the chain, in the order the policy checks them.
data MintRefusal
    = ExpiredValidity
    | NoReplies
    | ReplyNotHeld
    | DuplicateWitness
    | NotCheckpointState
    | UnlistedWitness
    | FutureDated
    | MalformedReply
    deriving stock (Eq, Show, Enum, Bounded)

-- | The refusal in the Lean's spelling.
chainName :: MintRefusal -> String
chainName = \case
    ExpiredValidity -> "expiredValidity"
    NoReplies -> "noReplies"
    ReplyNotHeld -> "replyNotHeld"
    DuplicateWitness -> "duplicateWitness"
    NotCheckpointState -> "notCheckpointState"
    UnlistedWitness -> "unlistedWitness"
    FutureDated -> "futureDated"
    MalformedReply -> "malformedReply"

-- ---------------------------------------------------------
-- Text and dates
-- ---------------------------------------------------------

-- | keripy's integer spelling, lowercase hexadecimal without leading zeros.
hexText :: Integer -> ByteString
hexText = respellHex

-- | The value of keripy's integer spelling: no leading zero, at most sixteen digits, lowercase hexadecimal.
hexValue :: ByteString -> Maybe Integer
hexValue t
    | BS.null t || BS.length t > 16 = Nothing
    | BS.length t > 1 && BS.isPrefixOf "0" t = Nothing
    | otherwise = BS.foldl' step (Just 0) t
  where
    step acc c = do
        n <- acc
        d <- digit c
        pure (n * 16 + d)
    digit c
        | c >= 48 && c <= 57 = Just (fromIntegral c - 48)
        | c >= 97 && c <= 102 = Just (fromIntegral c - 87)
        | otherwise = Nothing

{- | A threshold as keripy writes it in a reply, a JSON value: the quoted hexadecimal count of an unweighted threshold
(@"0"@ for the empty next keys of an abandoned checkpoint), the array of fraction strings of a weighted one, an array of
arrays when it has several clauses (the spelling the registration rebuilds signed inception events with). The datum has
already been read by the consumer decoder, which does not read group weights.
-}
thresholdText :: Data -> Maybe ByteString
thresholdText d = thresholdJson <$> (fromBuiltinData (BuiltinData d) :: Maybe Threshold)

-- | @YYYY-MM-DDTHH:MM:SS.ffffff+00:00@: thirty-two bytes, digits where a date has them, UTC only.
fixedForm :: ByteString -> Bool
fixedForm dt = BS.length dt == 32 && and (zipWith matches "dddd-dd-ddTdd:dd:dd.dddddd+00:00" (BC.unpack dt))
  where
    matches 'd' c = isDigit c
    matches m c = m == c

-- | Days from 1970-01-01 of a proleptic Gregorian date.
daysFromCivil :: Integer -> Integer -> Integer -> Integer
daysFromCivil y m d = era * 146097 + doe - 719468
  where
    y1 = if m <= 2 then y - 1 else y
    era = y1 `div` 400
    yoe = y1 - era * 400
    mp = (m + 9) `mod` 12
    doy = (153 * mp + 2) `div` 5 + d - 1
    doe = yoe * 365 + yoe `div` 4 - yoe `div` 100 + doy

{- | POSIX milliseconds of a date in fixed form, the microseconds dropped: never later than the true date. The date is
trusted to be in fixed form.
-}
dateMillis :: ByteString -> Integer
dateMillis dt =
    ((days * 24 + field 11 2) * 60 + field 14 2) * 60_000 + field 17 2 * 1000 + field 20 3
  where
    field from n = BS.foldl' (\acc c -> acc * 10 + fromIntegral c - 48) 0 (BS.take n (BS.drop from dt))
    days = daysFromCivil (field 0 4) (field 5 2) (field 8 2)

-- | The fixed-form text of POSIX milliseconds, microseconds zero; nothing outside the years 0000 to 9999.
dateText :: Integer -> Maybe ByteString
dateText ms
    | ms < 0 || ms >= 253_402_300_800_000 = Nothing
    | otherwise =
        Just . BC.pack $
            pad 4 year
                <> "-"
                <> pad 2 month
                <> "-"
                <> pad 2 day
                <> "T"
                <> pad 2 (rest `div` 3_600_000)
                <> ":"
                <> pad 2 (rest `div` 60_000 `mod` 60)
                <> ":"
                <> pad 2 (rest `div` 1000 `mod` 60)
                <> "."
                <> pad 3 (rest `mod` 1000)
                <> "000+00:00"
  where
    days = ms `div` 86_400_000
    rest = ms `mod` 86_400_000
    z = days + 719_468
    era = z `div` 146_097
    doe = z - era * 146_097
    yoe = (doe - doe `div` 1460 + doe `div` 36_524 - doe `div` 146_096) `div` 365
    doy = doe - (365 * yoe + yoe `div` 4 - yoe `div` 100)
    mp = (5 * doy + 2) `div` 153
    day = doy - (153 * mp + 2) `div` 5 + 1
    month = if mp < 10 then mp + 3 else mp - 9
    year = yoe + era * 400 + (if month <= 2 then 1 else 0)
    pad n v = let s = show v in replicate (n - length s) '0' <> s

-- ---------------------------------------------------------
-- The check
-- ---------------------------------------------------------

-- | The facts and the parts are the fixed forms keripy writes where the policy reads them or a decomposition could be ambiguous.
wellFormed :: Carried -> [ReplyParts] -> Bool
wellFormed Carried{..} replies =
    isJust (hexValue cdS)
        && BS.length cdD == 44
        && BS.length cdEt == 3
        && BS.length cdP `elem` [0, 44]
        && BS.length cdEeD == 44
        && BS.length cdDi `elem` [0, 44]
        && all
            ( \ReplyParts{..} ->
                BS.length rpSaid == 44
                    && BS.length rpWitness == 44
                    && BS.length rpSignature == 64
                    && BS.length rpAdt == 32
                    && isJust (hexValue rpF)
                    && fixedForm rpDt
            )
            replies

-- | An output holds a quantity of the asset.
quantityOf :: ByteString -> ByteString -> ObservedOutput -> Integer
quantityOf policy name out = sum [q | (p, n, q) <- ooAssets out, p == policy, n == name]

dataOfInline :: ByteString -> Maybe Data
dataOfInline bytes = case deserialiseFromBytes decode (BL.fromStrict bytes) of
    Right (rest, d) | BL.null rest -> Just d
    _ -> Nothing

{- | The finite upper bound of a transaction's validity range in POSIX milliseconds, inclusive or exclusive. The model's
@upper@ for a mint is the transaction's last valid instant ('lastInstant').
-}
data UpperBound = UpperBound
    { ubValue :: !Integer
    , ubInclusive :: !Bool
    }
    deriving stock (Eq, Show)

-- | The last instant the transaction is valid at: an inclusive bound U is U, an exclusive one U - 1 ms.
lastInstant :: UpperBound -> Integer
lastInstant (UpperBound u inclusive) = if inclusive then u else u - 1

{- | Lean @Action.mint@ over a redeemer, the reference inputs and the upper bound of the validity range (none: no finite
upper bound). The state policy and the application policy are the policy's parameters.
-}
mintVerdict ::
    ByteString ->
    ByteString ->
    MintRedeemer ->
    [ObservedOutput] ->
    Maybe UpperBound ->
    Either MintRefusal PresentedAttestation
mintVerdict statePolicy applicationPolicy MintRedeemer{..} outputs upperBound = do
    upper <- maybe (Left ExpiredValidity) Right (upperBound >>= \bound -> let u = lastInstant bound in u <$ dateText u)
    case rdReplies of
        [] -> Left NoReplies
        _ -> pure ()
    check MalformedReply (wellFormed rdCarried rdReplies)
    let registry = stateTokenName rdSeed applicationPolicy
        asset = activeTokenName (RegistryIdentity statePolicy registry) rdAid
    out <- maybe (Left NotCheckpointState) Right (find ((== 1) . quantityOf statePolicy asset) outputs)
    position <-
        maybe (Left NotCheckpointState) Right $
            inlineDatumBytes (ooDatum out) >>= dataOfInline >>= livePosition
    judge position registry upper
  where
    check refusal ok = if ok then Right () else Left refusal
    judge c registry upper = do
        let witnesses = psWitnesses c
            texts = map qb64WitnessVerkey witnesses
            held after = \case
                [] -> True
                reply@ReplyParts{..} : rest ->
                    ( rpPosition <= after
                        || case (at witnesses rpPosition, at texts rpPosition) of
                            (Just key, Just text) ->
                                rpWitness == text && verifyEd25519 key (rebuildBody rdAid rdCarried reply) rpSignature
                            _ -> True
                    )
                        && held rpPosition rest
        check ReplyNotHeld (held (-1) rdReplies)
        check DuplicateWitness (strictlyIncreasing (-1) rdReplies)
        check UnlistedWitness (all (\ReplyParts{rpPosition = p} -> p >= 0 && p < fromIntegral (length witnesses)) rdReplies)
        check NotCheckpointState (namesState c texts)
        bound <- maybe (Left FutureDated) Right (dateText upper)
        check FutureDated (all (\ReplyParts{rpDt} -> rpDt <= bound) rdReplies)
        oldest <- case map rpDt rdReplies of
            [] -> Left NoReplies
            d : ds -> Right (foldr min d ds)
        s <- maybe (Left MalformedReply) Right (hexValue (cdS rdCarried))
        pure
            PresentedAttestation
                { paRegistry = registry
                , paAid = psAid c
                , paAttestation =
                    Attestation
                        { atS = s
                        , atD = cdD rdCarried
                        , atEe = psSn c
                        , atK = psK c
                        , atN = psN c
                        , atAttestedAt = dateMillis oldest
                        , atCount = fromIntegral (length rdReplies)
                        }
                }
    strictlyIncreasing _ [] = True
    strictlyIncreasing after (ReplyParts{rpPosition = p} : rest) = p > after && strictlyIncreasing p rest
    namesState c texts =
        let Carried{..} = rdCarried
         in rdAid == psAid c
                && cdEeS == hexText (psSn c)
                && Just cdKt == thresholdText (keyThreshold (psK c))
                && cdK == keyDigests (psK c)
                && Just cdNt == thresholdText (keyThreshold (psN c))
                && cdN == map qb64Aid (keyDigests (psN c))
                && cdBt == hexText (psToad c)
                && cdB == texts
    at xs i
        | i < 0 = Nothing
        | otherwise = case drop (fromIntegral i) xs of
            x : _ -> Just x
            [] -> Nothing

-- | What the policy decided: a burn, or the attestation a mint certifies.
data Decision
    = Burned
    | Minted !PresentedAttestation
    deriving stock (Eq, Show)

-- | Why the policy refuses a transaction: the facts, or the token it mints (D14).
data PolicyRefusal
    = Facts !MintRefusal
    | NotOneUnitOfOneName
    | NameIsNotTheFacts
    deriving stock (Eq, Show)

{- | The policy over a transaction: the quantities it mints or burns under the policy by token name, the redeemer when it
decodes as a mint redeemer, the reference inputs and the upper bound. A burn is negative quantities only and checks nothing
else (the ledger enforces that the burner holds the tokens); a mint is exactly one unit of one name, the name of the facts
the replies verify (D14).
-}
transactionVerdict ::
    ByteString ->
    ByteString ->
    [(ByteString, Integer)] ->
    Maybe MintRedeemer ->
    [ObservedOutput] ->
    Maybe UpperBound ->
    Either PolicyRefusal Decision
transactionVerdict statePolicy applicationPolicy quantities redeemer outputs upperBound
    | not (null quantities) && all ((< 0) . snd) quantities = Right Burned
    | otherwise = do
        request <- maybe (Left NotOneUnitOfOneName) Right redeemer
        attested <- either (Left . Facts) Right (mintVerdict statePolicy applicationPolicy request outputs upperBound)
        case quantities of
            [(name, 1)]
                | name == attestationName attested -> Right (Minted attested)
                | otherwise -> Left NameIsNotTheFacts
            _ -> Left NotOneUnitOfOneName
