{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.StagingWindow
Description : What the journeys judge about the staging of a bundle before anything is signed: the slots left, the submissions counted

The unsigned bundle of a registry command is checked against the chain by Singular's @singular bundle-check@ before it is signed. What is left to the
journeys is judged here, from the numbers they gather: the window of validity slots left once the staging, the check, its controls, the signing and the
start of the submission have taken theirs, and the count of the submissions the provider forwarded, which must not move until the wallet signs and must
rise by exactly the bodies of the bundle afterwards. Nothing here reads the chain or opens a key.
-}
module Cardano.KERI.Deployment.StagingWindow (
    preSigningCountRefusals,
    postSubmitCountRefusals,
    ledgerHorizonSlot,
    stagesLongBound,
    windowRefusals,
    WindowVerdict (..),
    windowVerdict,
    Restage (..),
    maxStagingAttempts,
    restageAfter,
    AttemptOutcome (..),
    attemptOutcome,
    attemptPath,
    exclusiveOutputs,
    attemptArguments,
    receiptStatedBodies,
) where

import Data.Aeson (Result (..), Value (..), fromJSON)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Foldable (toList)
import Data.List (isPrefixOf, isSuffixOf, sort)
import Data.Maybe (fromMaybe)
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word64)

{- | What the provider's own count of forwarded submissions must show before anything is signed: as many as before the command ran, both after the staging
and the bundle check and again after every control, immediately before the wallet signs. The reasons it does not.
-}
preSigningCountRefusals :: Int -> Int -> Int -> [Text]
preSigningCountRefusals before staged signing =
    ["a submission was forwarded between the start of the command and the end of its staging and check" | staged /= before]
        <> ["a submission was forwarded between the start of the command and the moment before signing, after the refusal probes" | signing /= before]

-- | What the count must show after Singular's submit: the count before signing plus exactly the number of bodies of the bundle. The reasons it does not.
postSubmitCountRefusals :: Int -> Int -> Int -> [Text]
postSubmitCountRefusals signing after bodies =
    ["the submissions forwarded since signing are not exactly the number of bodies of the bundle" | after /= signing + bodies]

{- | Singular's ledger horizon of a body built at a tip, for a chain whose epochs are all @epochLength@ slots from slot 0 (the facade devnet; the pinned history gives the
anchor, here it is the multiple of the epoch's length): the slot @tip + horizonSlots@ (@horizonSlots = ceil (3k\/f)@) is projected, and the horizon is the first slot of the
epoch AFTER the one that holds it, except that when the projected slot IS the first slot of its epoch the horizon is that slot itself. Singular's rule, pinned revision,
@local-services\/Singular\/Registry\/NetworkTime.hs:352-383@ (@ledgerHorizon@; the equality branch is lines 368-372); the body's upper bound is then
@horizon - 1@ (@capValidityUpper@, @NetworkTime.hs:386-412@, with the one hour of @lib\/Singular\/State\/Assemble.hs:239-251@ far beyond it on this chain).
-}
ledgerHorizonSlot :: Integer -> Integer -> Integer -> Integer
ledgerHorizonSlot epochLength horizonSlots tip
    | future == anchor = anchor
    | otherwise = anchor + epochLength
  where
    future = tip + horizonSlots
    anchor = (future `div` epochLength) * epochLength

{- | Whether a body built at this tip gets the long bound: the horizon lies beyond the end of the epoch the tip is in. Not a phase written by hand: the strict result of
'ledgerHorizonSlot', so the equality case (the projected slot is exactly the next epoch's first slot, phase @epochLength - horizonSlots@) is the SHORT one, and the first
long phase is @epochLength - horizonSlots + 1@ (471 at 500 slots with @ceil (3k\/f) = 30@; 291 with @ceil (3k\/f) = 210@, the security parameter 70 of the chain the external journeys run on).
-}
stagesLongBound :: Integer -> Integer -> Integer -> Bool
stagesLongBound epochLength horizonSlots tip = ledgerHorizonSlot epochLength horizonSlots tip > (tip `div` epochLength + 1) * epochLength

{- | What the validity window of a staged bundle must show before anything is signed. One integral deadline is bound to each staged body identity before any bound is
reduced to a minimum: the bundle's bodies are the expected ones (each with the hexadecimal identity and the deadline the bundle records, which Singular proves against the
body), and the receipt must state, for the body at the same position, that same identity and one finite integral upper bound equal to the deadline the bundle records. A
missing, non-numeric, fractional, negative, out-of-range, unmatched or partial entry is a refusal naming its body, never a skipped row; the nearest bound is then judged
against the tip and the slots the rest of the step needs. Arguments: the bundle's bodies, the receipt's bodies (see 'receiptStatedBodies'), the tip slot, the needed slots.
The reasons the window does not hold.
-}
windowRefusals :: [(Text, Maybe Word64)] -> [(Maybe Text, Maybe Integer)] -> Integer -> Integer -> [Text]
windowRefusals bundleBodies receiptBodies tip needed =
    structuralRefusals bundleBodies receiptBodies
        <> [reason | Just (_, reason) <- [shortfall receiptBodies tip needed]]

-- | The refusals that say the receipt and the bundle do not agree: nothing about the time left. A later staging cannot cure them.
structuralRefusals :: [(Text, Maybe Word64)] -> [(Maybe Text, Maybe Integer)] -> [Text]
structuralRefusals bundleBodies receiptBodies =
    ["the bundle holds no body" | null bundleBodies]
        <> ["the receipt states " <> shown (length receiptBodies) <> " bodies for a bundle of " <> shown (length bundleBodies) | length receiptBodies /= length bundleBodies]
        <> concat
            [ ["body " <> shown position <> ": the receipt names " <> fromMaybe "no identity" receiptIdentity <> ", the bundle " <> identity | receiptIdentity /= Just identity]
                <> ["body " <> shown position <> ": the receipt states no finite integral upper bound" | Nothing <- [stated]]
                <> ["body " <> shown position <> ": the bundle records no deadline" | Nothing <- [recorded]]
                <> ["body " <> shown position <> ": the receipt's bound " <> shown s <> " is not the bundle's deadline " <> shown (toInteger r) | Just s <- [stated], Just r <- [recorded], s /= toInteger r]
            | (position, (identity, recorded), (receiptIdentity, stated)) <- zip3 [1 :: Int ..] bundleBodies receiptBodies
            ]

-- | The nearest upper bound the receipt states and the reason, when it leaves fewer slots after the tip than the rest of the step needs.
shortfall :: [(Maybe Text, Maybe Integer)] -> Integer -> Integer -> Maybe (Integer, Text)
shortfall receiptBodies tip needed = case sort [b | (_, Just b) <- receiptBodies] of
    nearest : _
        | nearest - tip < needed ->
            Just (nearest, "the nearest upper bound " <> shown nearest <> " leaves " <> shown (nearest - tip) <> " slots after the tip " <> shown tip <> "; needed " <> shown needed)
    _ -> Nothing

shown :: (Show a) => a -> Text
shown = Text.pack . show

{- | What the window of a staged bundle came to. 'WindowShort' is the one thing a later staging cures: the bundle and the receipt agree, and the nearest upper bound (the
slot it carries) leaves fewer slots than the rest of the step needs, the time having gone to a slow runner. 'WindowRefused' is every other reason, alone or beside a short
window: the receipt and the bundle disagree, and a new bundle would not change that.
-}
data WindowVerdict
    = WindowHolds
    | WindowShort Integer Text
    | WindowRefused [Text]
    deriving (Eq, Show)

-- | The verdict on the same arguments as 'windowRefusals'; its reasons are the same ones, so that no refusal is lost by sorting it into a kind.
windowVerdict :: [(Text, Maybe Word64)] -> [(Maybe Text, Maybe Integer)] -> Integer -> Integer -> WindowVerdict
windowVerdict bundleBodies receiptBodies tip needed =
    case (structuralRefusals bundleBodies receiptBodies, shortfall receiptBodies tip needed) of
        ([], Nothing) -> WindowHolds
        ([], Just (nearest, reason)) -> WindowShort nearest reason
        (structural, Nothing) -> WindowRefused structural
        (structural, Just (_, reason)) -> WindowRefused (structural <> [reason])

-- | What an external step does after a window verdict that did not hold.
data Restage
    = -- | Stage a new bundle once the chain's tip is at or past this slot: the nearest upper bound of the bundle just refused, at which Singular counts that bundle dead (a write stops on a pending bundle until then).
      RestageAfterSlot Integer
    | -- | Fail now, naming every attempt.
      NoRestage
    deriving (Eq, Show)

-- | The most times an external step stages its bundle: the first and two more.
maxStagingAttempts :: Int
maxStagingAttempts = 3

{- | Whether the attempt (counted from 1) that came to this verdict is staged again: only a short window, and only while an attempt remains. A refusal of any other kind, at any attempt, fails the step at
once.
-}
restageAfter :: Int -> WindowVerdict -> Restage
restageAfter attempt (WindowShort nearest _) | attempt < maxStagingAttempts = RestageAfterSlot nearest
restageAfter _ _ = NoRestage

{- | The identity and the validity upper bound the receipt of a staged bundle states for each body, in the receipt's order: @bundle.transactions[]@, @identity@ and
@deadline@. An identity that is not text, or a deadline that is not a finite non-negative integer of the slot range (text, a fraction, a negative, null, a number beyond
it), is nothing; a receipt without the list has no body at all. Nothing is dropped: a body without a bound stays in its place, so the count is the receipt's count.
-}
receiptStatedBodies :: Value -> [(Maybe Text, Maybe Integer)]
receiptStatedBodies receipt = case receipt of
    Object o
        | Just (Object bundle) <- KeyMap.lookup "bundle" o
        , Just (Array transactions) <- KeyMap.lookup "transactions" bundle ->
            [(identityOf entry, boundOf entry) | entry <- toList transactions]
    _ -> []
  where
    identityOf (Object entry) | Just (String identity) <- KeyMap.lookup "identity" entry = Just identity
    identityOf _ = Nothing
    boundOf (Object entry) | Just n <- KeyMap.lookup "deadline" entry = case fromJSON n :: Result Word64 of
        Success slot -> Just (toInteger slot)
        Error _ -> Nothing
    boundOf _ = Nothing

{- | What an attempt of an external step comes to, from the refusals that are not about the window and the verdict on the window. A refusal of the first kind fails the step at once,
whatever the window shows: a short window must not start another attempt over a defect of this one (a witness already on a staged body, a wallet that moved, a submission that was
forwarded), so that a clean second attempt cannot turn a red step green. Only when there is none does the window decide.
-}
data AttemptOutcome
    = -- | Go on with the attempt.
      AttemptProceeds
    | -- | Stage again once the tip is at or past this slot.
      AttemptStagesAgainAfter Integer
    | -- | Fail now, for these reasons that are not the window's.
      AttemptFailsOn [Text]
    | -- | Fail now, for the window's own reasons.
      AttemptFailsOnWindow
    deriving (Eq, Show)

-- | The outcome of the attempt (counted from 1) given the refusals not about the window and the verdict on the window.
attemptOutcome :: Int -> [Text] -> WindowVerdict -> AttemptOutcome
attemptOutcome attempt others verdict
    | not (null others) = AttemptFailsOn others
    | WindowHolds <- verdict = AttemptProceeds
    | otherwise = case restageAfter attempt verdict of
        RestageAfterSlot slot -> AttemptStagesAgainAfter slot
        NoRestage -> AttemptFailsOnWindow

{- | The path an exclusive output of a command takes at an attempt: the path itself at the first, a name of its own after. A command creates its output files exclusively (Singular's
bundle and the attestation reference of @attestation publish@ alike), and an attempt that was refused has already written its own.
-}
attemptPath :: Int -> FilePath -> FilePath
attemptPath attempt path
    | attempt <= 1 = path
    | otherwise = path <> ".attempt-" <> show attempt

{- | The exclusive outputs of a command line: the value of every flag whose name ends in @-out@, in the order the line gives them (@--attestation-reference-out PATH@, @--overlay-out PATH@).
A flag with no value after it names none.
-}
exclusiveOutputs :: [String] -> [FilePath]
exclusiveOutputs (flag : path : rest)
    | "--" `isPrefixOf` flag && "-out" `isSuffixOf` flag = path : exclusiveOutputs rest
    | otherwise = exclusiveOutputs (path : rest)
exclusiveOutputs _ = []

-- | The command line of an attempt: the line with each exclusive output at the path of that attempt, every other word as it was.
attemptArguments :: Int -> [String] -> [String]
attemptArguments attempt (flag : path : rest)
    | "--" `isPrefixOf` flag && "-out" `isSuffixOf` flag = flag : attemptPath attempt path : attemptArguments attempt rest
    | otherwise = flag : attemptArguments attempt (path : rest)
attemptArguments _ line = line
