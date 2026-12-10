{- |
Module      : Cardano.KERI.AID.E2E.Rejection
Description : what a rejected transaction was rejected for

The node's rejection of a submitted transaction arrives as the rendering of a
list of ledger failures. A test that says a transaction was refused for one
reason reads the whole set, not a fragment of it.
-}
module Cardano.KERI.AID.E2E.Rejection (
    ExpiredInterval (..),
    ExpiredValidityInterval (..),
    Verdict (..),
    classifyRejection,
    ledgerRejection,
    refuseExpiry,
    refuseSpentInterval,
    refuseExpiryBeside,
    withoutExpiry,
    retryExpiredWith,
    retryableExpiry,
    consumedInputAlone,
    expiredAmong,
    expiredInterval,
    renderExpiry,
    renderedElements,
) where

import Control.Exception (Exception, catch, throwIO)
import Control.Monad (when)
import Data.ByteString.Char8 qualified as B8
import Data.Char (isDigit)
import Data.List (intercalate, isPrefixOf, stripPrefix, tails)
import Data.Maybe (listToMaybe)

{- | A rejection of the ledger for a validity interval that had already ended when the transaction was
checked: the lower and upper slot of the interval and the slot it was checked at.
-}
data ExpiredInterval = ExpiredInterval
    { eiLower :: !Integer
    , eiUpper :: !Integer
    , eiCheckedAt :: !Integer
    }
    deriving stock (Show, Eq)

{- | Whether a rejection is exactly the ledger's rejection of an expired validity interval (#382):
the one failure @OutsideValidityIntervalUTxO@, with an interval that ends at or before the slot the
transaction was checked at. A transaction checked before its interval starts, or rejected for
anything else besides, is not an expiry.
-}
expiredInterval :: String -> Maybe ExpiredInterval
expiredInterval rendered = do
    (expiry, afterNumber) <- expiryWithRest ("ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure " <> outside) rendered
    -- the failure list holds nothing else: the failure closes and the list ends
    _ <- stripPrefix ")))" afterNumber >>= stripPrefix " :| [])"
    pure expiry

{- | The same expiry, found among other failures of one rejection: the ledger reports every failure of a
transaction, so a transaction built for a consumed input and checked after its interval carries both. It
is still the interval that ended, and a transaction planned again over a fresh interval shows what remains.
-}
expiredAmong :: String -> Maybe ExpiredInterval
expiredAmong rendered = fst <$> expiryWithRest ("UtxoFailure " <> outside) rendered

outside :: String
outside = "(OutsideValidityIntervalUTxO (ValidityInterval {invalidBefore = SJust (SlotNo "

{- | What the ledger's rejection of a submitted transaction says about its validity interval (#382). Only
a rejection whose one failure is the expiry of the interval is the expiry of a step that can be run again; an
expiry beside other failures is a rejection that has a cause of its own.
-}
data Verdict
    = -- | the only failure is an interval that had ended
      SoleExpiry ExpiredInterval
    | -- | an interval that had ended, and other failures with it
      ExpiryBesideOthers ExpiredInterval
    | -- | no expired interval: a refusal of the domain, or another ledger failure
      NoExpiry
    deriving stock (Show, Eq)

classifyRejection :: String -> Verdict
classifyRejection rendered = case (expiredInterval rendered, expiredAmong rendered) of
    (Just expiry, _) -> SoleExpiry expiry
    (Nothing, Just expiry) -> ExpiryBesideOthers expiry
    (Nothing, Nothing) -> NoExpiry

{- | The expiry a step is run again for, if any: the sole expiry, and nothing else. An expiry beside other
failures is a rejection with a cause of its own; a refusal of the domain, or a regression that is not refused,
has no expiry at all, and neither is run again.
-}
retryableExpiry :: Verdict -> Maybe ExpiredInterval
retryableExpiry (SoleExpiry expiry) = Just expiry
retryableExpiry _ = Nothing

{- | The ledger rejected a transaction because its validity interval had ended: it was correct when it was
built, and the clock moved on. The flag says whether the expiry was the only failure.
-}
data ExpiredValidityInterval = ExpiredValidityInterval String ExpiredInterval Bool

instance Show ExpiredValidityInterval where
    show (ExpiredValidityInterval label expiry alone) =
        label <> ": " <> renderExpiry expiry <> (if alone then "" else " (beside other failures of the rejection)")

instance Exception ExpiredValidityInterval

{- | A rejection of a submitted transaction that must be accepted: the sole expiry of its interval is thrown as
such, so that the step can be run again; any other rejection fails as it always did, an expiry beside other
failures included, with the expiry named in the message and no second attempt.
-}
ledgerRejection :: String -> B8.ByteString -> IO a
ledgerRejection label reason = case classifyRejection text of
    SoleExpiry expiry -> throwIO (ExpiredValidityInterval label expiry True)
    ExpiryBesideOthers expiry ->
        fail (label <> " rejected, with an expired validity interval beside other failures (" <> renderExpiry expiry <> "): " <> text)
    NoExpiry -> fail (label <> " rejected: " <> text)
  where
    text = B8.unpack reason

{- | A step that has waited for its interval to open and then reads the tip at or past the interval's exclusive upper slot has a body it knows the
ledger will reject: it is not submitted, and the expiry is thrown as the ledger's would be (with the slot the tip was read at), so that the step is run
again, which plans over what is left or finds the span it belongs to spent.
-}
refuseSpentInterval :: String -> Integer -> Integer -> Integer -> IO ()
refuseSpentInterval label lower upper tip =
    when (tip >= upper) $
        throwIO (ExpiredValidityInterval label (ExpiredInterval lower upper tip) True)

{- | A negative control is refused for its own reason: the sole expiry of its interval is not that refusal, and is
thrown as such so that the control is run again over a fresh interval. Anything else, an expiry beside other
failures included, is left to the control's own check of what it was refused for.
-}
refuseExpiry :: String -> B8.ByteString -> IO ()
refuseExpiry label reason = case retryableExpiry (classifyRejection (B8.unpack reason)) of
    Just expiry -> throwIO (ExpiredValidityInterval label expiry True)
    Nothing -> pure ()

{- | A control that expects one named refusal: the sole expiry runs it again, and so does an expiry beside
exactly the failures it expects (the rejection without the expiry satisfies the given test). An expiry beside
anything else is not run again: the control's own check fails on it, and the unrelated failure surfaces.
-}
refuseExpiryBeside :: (String -> Bool) -> String -> B8.ByteString -> IO ()
refuseExpiryBeside expected label reason = case classifyRejection text of
    SoleExpiry expiry -> throwIO (ExpiredValidityInterval label expiry True)
    ExpiryBesideOthers expiry | maybe False expected (withoutExpiry text) -> throwIO (ExpiredValidityInterval label expiry False)
    _ -> pure ()
  where
    text = B8.unpack reason

{- | The rendered rejection with its expired-interval failure taken out of the list of failures: what the
ledger reported besides the expiry, in the shape the other readers of a rejection expect. Nothing when the
rejection has no expired-interval failure, or has nothing else.
-}
withoutExpiry :: String -> Maybe String
withoutExpiry rendered = do
    (before, afterMarker) <- breakOnMarker "ConwayApplyTxError (" rendered
    (firstFailure, afterBar) <- breakAtList afterMarker
    let failures = firstFailure : renderedElements afterBar
        isExpiry failure = "ConwayUtxowFailure (UtxoFailure (OutsideValidityIntervalUTxO" `isPrefixOf` failure
        others = filter (not . isExpiry) failures
    case (others, length others < length failures) of
        (kept : rest, True) -> Just (before <> "ConwayApplyTxError (" <> kept <> " :| [" <> intercalate ", " rest <> "])")
        _ -> Nothing
  where
    breakOnMarker marker text = listToMaybe [(take n text, drop (n + length marker) text) | (n, rest) <- zip [0 ..] (tails text), marker `isPrefixOf` rest]
    -- the first failure of the list ends at the list marker, outside any nesting
    breakAtList = go (0 :: Int) ""
      where
        go _ _ [] = Nothing
        go depth acc text@(character : rest)
            | depth == 0, Just after <- stripPrefix " :| [" text = Just (reverse acc, after)
            | character `elem` ("([{" :: String) = go (depth + 1) (character : acc) rest
            | character `elem` (")]}" :: String) = go (depth - 1) (character : acc) rest
            | otherwise = go depth (character : acc) rest

{- | Run a step again, over a fresh interval, when its attempt threw the expiry of its interval, up to the
given number of attempts; the last expiry, and anything else thrown, passes through at once. The step plans
its interval, builds and submits inside the action.
-}
retryExpiredWith :: (String -> IO ()) -> Int -> String -> IO a -> IO a
retryExpiredWith say attempts label action = attempt 1
  where
    attempt n =
        action `catch` \failure@(ExpiredValidityInterval _ expiry _) ->
            if n >= attempts
                then throwIO failure
                else do
                    say (label <> ": attempt " <> show n <> " of " <> show attempts <> ": " <> renderExpiry expiry <> "; planning a fresh interval and rebuilding")
                    attempt (n + 1)

-- | The first expired interval after a marker, and what follows its slot numbers.
expiryWithRest :: String -> String -> Maybe (ExpiredInterval, String)
expiryWithRest marker rendered = do
    rest <- listToMaybe [after | text <- tails rendered, Just after <- [stripPrefix marker text]]
    (lower, afterLower) <- number rest
    afterUpperMarker <- stripPrefix "), invalidHereafter = SJust (SlotNo " afterLower
    (upper, afterUpper) <- number afterUpperMarker
    afterChecked <- stripPrefix ")}) (SlotNo " afterUpper
    (checked, afterNumber) <- number afterChecked
    if checked >= upper then Just (ExpiredInterval lower upper checked, afterNumber) else Nothing
  where
    number text = case span isDigit text of
        ([], _) -> Nothing
        (digits, after) -> Just (read digits, after)

-- | What an expiry says in the output: a ledger expiry of the interval, not a rejection about the domain.
renderExpiry :: ExpiredInterval -> String
renderExpiry (ExpiredInterval lower upper checked) =
    "LEDGER EXPIRY OF THE VALIDITY INTERVAL, not a domain rejection: interval ["
        <> show lower
        <> ","
        <> show upper
        <> ") checked at slot "
        <> show checked
        <> ", "
        <> show (checked - upper)
        <> " slots after its end, "
        <> show (checked - lower)
        <> " slots after it opened"

{- | Whether a rejection is exactly the rejection of a transaction that spends an
input that no longer exists, given the input as it renders and the index of its
spend in the transaction. Four failures follow from the missing input and no
others: the input is not there, the value no longer balances, the input cannot
be translated for the scripts, and the redeemer of its spend has nothing to
redeem. Another input, a further failure or a missing one is not that rejection.
-}
consumedInputAlone :: String -> Int -> String -> Bool
consumedInputAlone input index rendered =
    case listToMaybe [rest | text <- tails rendered, Just rest <- [stripPrefix marker text]] of
        Just rest -> case renderedElements rest of
            [imbalance, translation, redeemer] ->
                imbalanceHead `isPrefixOf` imbalance
                    && translatesMissing translation
                    && redeemer == extraRedeemer
            _ -> False
        Nothing -> False
  where
    marker =
        "ConwayApplyTxError (ConwayUtxowFailure (UtxoFailure (BadInputsUTxO (NonEmptySet (fromList ["
            <> input
            <> "])))) :| ["
    imbalanceHead = "ConwayUtxowFailure (UtxoFailure (ValueNotConservedUTxO "
    translationHead =
        "ConwayUtxowFailure (UtxoFailure (UtxosFailure (CollectErrors (BadTranslation (BabbageContextError (AlonzoContextError (TranslationLogicMissingInput ("
            <> input
    translatesMissing translation =
        case stripPrefix translationHead translation of
            Just after ->
                let (closers, tailing) = span (== ')') after
                 in not (null closers)
                        && " :| []" `isPrefixOf` tailing
                        && all (== ')') (drop 6 tailing)
            Nothing -> False
    extraRedeemer =
        "ConwayUtxowFailure (ExtraRedeemers (ConwaySpending (AsIx {unAsIx = "
            <> show index
            <> "}) :| []))"

{- | The elements of a rendered list, given the text after its opening bracket:
split at the commas outside any nesting, up to the closing bracket.
-}
renderedElements :: String -> [String]
renderedElements = go (0 :: Int) ""
  where
    go _ accumulated [] = [reverse accumulated]
    go depth accumulated (character : rest)
        | character `elem` opening = go (depth + 1) (character : accumulated) rest
        | character `elem` closing = go (depth - 1) (character : accumulated) rest
        | character == ']' && depth == 0 = [reverse accumulated]
        | character == ']' = go (depth - 1) (character : accumulated) rest
        | character == ',' && depth == 0 =
            reverse accumulated : go 0 "" (dropWhile (== ' ') rest)
        | otherwise = go depth (character : accumulated) rest
    opening, closing :: String
    opening = "([{"
    closing = ")}"
