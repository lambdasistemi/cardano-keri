{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryClaimCommandSpec
Description : the registry claim command: its question, its receipt and its refusals

The command is run whole through its entry point over the same prepared registry as the advance examples, whose
checkpoint a fold delivered, so the history the command reads holds the event that wrote it. What the command submits
is evaluated by the ledger's script evaluation. The person asked is the test's own. This shows the command's entry
point over a recorded session, not the packaged binary and not a run on a chain.
-}
module Cardano.KERI.Deployment.RegistryClaimCommandSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..))
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumFromData, recordedDatumToData)
import Cardano.KERI.AID.Release (ClaimTerms (..), releaseClaimTerms)
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Claim (RegistryClaimSettings (..), runRegistryClaimAsking)
import Cardano.KERI.Deployment.Registry.Command.Common (renderAddress, renderInstantUtc, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking (..))
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec hiding (spec)
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryClaimSpec (claimable, evaluatorTime)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), loadBlueprint)
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL)
import Control.Monad (forM_)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (findIndex, isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust, listToMaybe)
import Data.Text qualified as T
import Lens.Micro ((&), (.~))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf, usualSpan)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.IO (hPutStrLn, stderr)
import Test.Hspec

-- | The rotation with the receipts the registry asks for, and the same rotation with none.
receipted, unreceipted :: Made
receipted = claimable [0x70, 0x71, 0x72]
unreceipted = claimable []

-- | The command asking the person given, with or without @--yes@.
claimBy :: Asking -> Bool -> Command
claimBy person yes resolver writer settings =
    runRegistryClaimAsking person resolver writer RegistryClaimSettings{rcRotation = settings, rcYes = yes}

-- | Nobody at a terminal: a question would fail the example.
nobody :: Asking
nobody = Asking (pure False) (\question -> fail ("asked with nobody at a terminal: " <> question)) 0

-- | A person at a terminal who answers every question this way, and the questions they were asked.
answering :: Maybe String -> IO (Asking, IO [String])
answering answer = do
    asked <- newIORef []
    let ask question = do
            modifyIORef' asked (<> [question])
            hPutStrLn stderr question
            pure answer
    pure (Asking (pure True) ask 0, readIORef asked)

-- | The run over a chain whose time the ledger's evaluation reads as the runtime does.
timed :: Prepared -> Run
timed prepared = plainly{runOver = evaluatorTime (preparedWorld prepared)}

claimed :: Asking -> Bool -> Prepared -> Made -> IO Ran
claimed person yes prepared made = ranWith (claimBy person yes) (timed prepared) prepared [made]

-- | The claim the chain holds for the identifier.
heldClaim :: Prepared -> IO SuspensionClaim
heldClaim prepared = do
    chain <- readIORef (worldChain (preparedWorld prepared))
    case [claim | out <- Map.elems (chainOutputs chain), Just (CheckpointClaimedDatum _ claim) <- [inlineDatumOf out >>= recordedDatumFromData]] of
        [claim] -> pure claim
        other -> fail ("the chain holds " <> show (length other) <> " claims")

-- | When the question says the claim can be settled from: the end of a window asked now, and the registry's window after it.
foretold :: Prepared -> IO String
foretold prepared = do
    let world = preparedWorld prepared
        window = claimWindowMilliseconds (claimTermsOf prepared)
    asked <- rtWindowWithin (evaluatorTime world (runtimeOf noFaults world)) (min usualSpan window)
    end <- maybe (fail "no window") (pure . windowEndMs) asked
    pure (renderInstantUtc (end + window))

claimTermsOf :: Prepared -> ClaimTerms
claimTermsOf = termsClaim . fst . termsOf

-- | The amounts a question states, in ADA: the stake, what a settlement pays, and the two parts a refutation makes of the stake.
data Amounts = Amounts String String String String

releaseAmounts, otherAmounts :: Amounts
releaseAmounts = Amounts "22" "27" "13.2" "8.8"
otherAmounts = Amounts "30" "35" "10" "20"

-- | The prepared registry whose claims have a window of 40 seconds and a stake and treasury part of their own.
prepareOtherTerms :: IO Prepared
prepareOtherTerms = prepareOver otherWorld claimant Unclaimed claimedFirst
  where
    otherWorld = do
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
        let checkpoint = registryCheckpointTerms testTerms
            claim = releaseClaimTerms{claimWindowMilliseconds = 40_000, claimStake = 30_000_000, claimRefutedTreasuryAmount = 10_000_000}
        newWorldWith testTerms{registryMaxEquivocators = Just 1, registryCheckpointTerms = checkpoint{termsClaim = claim}} blueprint 1_000

-- | The lines of the question, given the amounts, the time it foretells and what it says of the receipts.
questionLines :: Amounts -> String -> String -> [String]
questionLines (Amounts stake paid treasury refuter) time lastLine =
    [ "ckeri: a claim on " <> T.unpack aid <> " at sequence number 0, for the rotation to 1"
    , "ckeri: it locks " <> stake <> " ADA of your wallet"
    , "ckeri: if nobody refutes it, it can be settled from about " <> time <> ", and you are paid " <> paid <> " ADA"
    , "ckeri: the claimed rotation, or one with a lower sequence number, confirmed by the checkpoint's witnesses refutes it; you then lose the " <> stake <> " ADA: " <> treasury <> " to the treasury, " <> refuter <> " to whoever refutes it"
    , lastLine
    ]

withReceipts, withoutReceipts :: String
withReceipts = "ckeri: this rotation has its receipts, so anyone can refute the claim; to move the checkpoint use ckeri registry advance"
withoutReceipts = "ckeri: the file has too few receipts of the checkpoint's witnesses; if they still run, ask them first: with their receipts the rotation can be advanced, and also refutes this claim"

theQuestion :: String
theQuestion = "Open the claim? [y/N]"

-- | The lines appear in what was said, in this order, before the signer is asked.
saysBeforeSigning :: Ran -> [String] -> Expectation
saysBeforeSigning ran wanted = do
    let said = lines (ranSaid ran)
        position line = findIndex (== line) said
        signer = findIndex (signerAsked `isInfixOf`) said
    map (isJust . position) wanted `shouldBe` map (const True) wanted
    let places = [place | Just place <- map position wanted]
    first <- maybe (fail "nothing is wanted of what was said") pure (listToMaybe places)
    places `shouldBe` [first .. first + length places - 1]
    signer `shouldSatisfy` maybe False (> maximum places)

spec :: Spec
spec = describe "the registry claim command" $ do
    describe "the question" $ do
        it "says what the claim locks, when it can be settled and what refutes it, then asks; yes claims" $ do
            prepared <- prepare Unclaimed claimedFirst
            time <- foretold prepared
            (person, asked) <- answering (Just "y")
            sent <- submissionsMade (preparedWorld prepared)
            ran <- claimed person False prepared unreceipted
            ranCode ran `shouldBe` ExitSuccess
            asked `shouldReturn` [theQuestion]
            saysBeforeSigning ran (questionLines releaseAmounts time withoutReceipts <> [theQuestion])
            submissionsMade (preparedWorld prepared) `shouldReturn` (sent + 1)
        it "warns of a rotation that has its receipts" $ do
            prepared <- prepare Unclaimed claimedFirst
            time <- foretold prepared
            (person, _) <- answering (Just "yes")
            ran <- claimed person False prepared receipted
            ranCode ran `shouldBe` ExitSuccess
            saysBeforeSigning ran (questionLines releaseAmounts time withReceipts <> [theQuestion])
            receiptField "rotation-receipts" (ranOut ran) `shouldBe` Just "sufficient"
        forM_ [("n", Just "n"), ("an empty line", Just ""), ("the end of the input", Nothing)] $ \(what, answer) ->
            it ("claims nothing when the answer is " <> what) $ do
                prepared <- prepare Unclaimed claimedFirst
                (person, asked) <- answering answer
                refusedUnbuiltBy
                    (\checkpoint log' -> ranWith (claimBy person False) (timed checkpoint) checkpoint log')
                    prepared
                    [unreceipted]
                    "not-claimed: nothing was locked: you did not confirm"
                asked `shouldReturn` [theQuestion]
        forM_ [("with --yes", True, True), ("with nobody at a terminal", False, False)] $ \(what, yes, terminal) ->
            it ("claims " <> what <> " without asking, and says the same lines") $ do
                prepared <- prepare Unclaimed claimedFirst
                time <- foretold prepared
                (present, asked) <- answering (Just "n")
                ran <- claimed (if terminal then present else nobody) yes prepared unreceipted
                ranCode ran `shouldBe` ExitSuccess
                asked `shouldReturn` []
                saysBeforeSigning ran (questionLines releaseAmounts time withoutReceipts)
                ranSaid ran `shouldNotContain` theQuestion
        it "reads the time and the amounts from the registry's terms, not from the release's" $ do
            prepared <- prepareOtherTerms
            time <- foretold prepared
            (person, _) <- answering (Just "y")
            ran <- claimed person False prepared unreceipted
            saysBeforeSigning ran (questionLines otherAmounts time withoutReceipts)
            receiptField "claim-stake" (ranOut ran) `shouldBe` Just "30000000"
    describe "an accepted claim" $ do
        it "reports what it spent and made, the number claimed, the stake and the time it can be settled from" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- claimed nobody False prepared unreceipted
            ranCode ran `shouldBe` ExitSuccess
            claim <- heldClaim prepared
            let field name = receiptField name (ranOut ran)
                from = scOpenedAt claim + claimWindowMilliseconds (claimTermsOf prepared)
            scSuspender claim `shouldBe` serialiseAddr walletAddress
            field "checkpoint-spent" `shouldBe` Just (renderTxIn (fst (preparedSpent prepared)))
            map field ["claimed-sequence-number", "claim-stake", "settle-from", "settle-from-ms", "rotation-receipts"]
                `shouldBe` map Just ["1", "22000000", renderInstantUtc from, show from, "missing"]
            map (isJust . field) ["claim-transaction", "claim-fee", "checkpoint-output"] `shouldBe` [True, True, True]
            field "sequence" `shouldBe` Nothing
        it "says on the error output from when it can be settled, and that advance can refute it" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- claimed nobody False prepared unreceipted
            claim <- heldClaim prepared
            let from = renderInstantUtc (scOpenedAt claim + claimWindowMilliseconds (claimTermsOf prepared))
                said = lines (ranSaid ran)
            said `shouldContain` ["ckeri: from " <> from <> " this claim can be settled: ckeri registry settle"]
            said `shouldContain` ["ckeri: until a settlement is on the chain, ckeri registry advance can refute it, and you then lose the stake"]
            ranSaid ran `shouldNotContain` "belongs to the body"
        it "says with a bundle that the time belongs to the body of that bundle" $ do
            prepared <- prepare Unclaimed claimedFirst
            let outside = (timed prepared){runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "claim.bundle"}
            ran <- ranWith (claimBy nobody False) outside prepared [unreceipted]
            ranCode ran `shouldBe` ExitSuccess
            ranSaid ran `shouldContain` "ckeri: that time belongs to the body of this bundle; a bundle written again has another"
            receiptField "settle-from" (ranOut ran) `shouldSatisfy` isJust
    describe "a checkpoint that takes no claim" $ do
        it "claimed: says from when it can be settled, and what can refute it" $ do
            prepared <- prepare UnderClaim claimedFirst
            claim <- heldClaim prepared
            let from = renderInstantUtc (scOpenedAt claim + claimWindowMilliseconds (claimTermsOf prepared))
            refusedUnbuiltBy
                (ranWith (claimBy nobody True) (timed prepared))
                prepared
                [first']
                ( "checkpoint-claimed: a claim is already open on checkpoint "
                    <> show (fst (preparedSpent prepared))
                    <> "; it can be settled from "
                    <> from
                    <> " (ckeri registry settle), or refuted until a settlement is on the chain (ckeri registry advance)"
                )
        it "suspended: names the command that ends it" $ do
            prepared <- prepare Suspended claimedFirst
            refusedUnbuiltBy
                (ranWith (claimBy nobody True) (timed prepared))
                prepared
                [first']
                ("checkpoint-suspended: checkpoint " <> show (fst (preparedSpent prepared)) <> " is already suspended, on the rotation to sequence number 1; ckeri registry lift ends that")
        it "frozen: says that no claim can be opened on it" $ do
            prepared <- prepare Unclaimed claimedFirst
            freeze prepared
            refusedUnbuiltBy
                (ranWith (claimBy nobody True) (timed prepared))
                prepared
                [first']
                ("checkpoint-frozen: checkpoint " <> show (fst (preparedSpent prepared)) <> " is frozen and holds no freeze bond, so no claim can be opened on it")
        it "is never asked about" $ do
            prepared <- prepare UnderClaim claimedFirst
            (person, asked) <- answering (Just "y")
            ran <- claimed person False prepared first'
            ranCode ran `shouldBe` exitCodeOf ClientRefusal
            asked `shouldReturn` []
    describe "the refusals of the export and of the evaluation" $ do
        it "refuses an export with no later rotation in the words of advance, which name no receipt" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- ranWith (claimBy nobody True) (timed prepared) prepared []
            ranCode ran `shouldBe` exitCodeOf ClientRefusal
            ranSaid ran `shouldContain` "ckeri: registry claim refused by the command, before any transaction: "
            ranSaid ran `shouldContain` "the live checkpoint output is where it was"
            filter ("receipt" `isInfixOf`) (lines (ranSaid ran)) `shouldBe` []
        it "says an evaluation's refusal in the provider's words, and sends nothing" $ do
            prepared <- prepare Unclaimed claimedFirst
            refusedByTheEvaluation (claimBy nobody True) "claim" prepared

-- | The checkpoint the command finds, frozen.
freeze :: Prepared -> IO ()
freeze prepared = do
    let world = preparedWorld prepared
        (ref, _) = preparedSpent prepared
    chain <- readIORef (worldChain world)
    out <- maybe (fail "no checkpoint") pure (Map.lookup ref (chainOutputs chain))
    facts <- case inlineDatumOf out >>= recordedDatumFromData of
        Just (NoRecordDatum live@CheckpointLive{}) -> pure live{lvFrozen = True}
        other -> fail ("not a live checkpoint: " <> show other)
    let frozen = out & datumTxOutL .~ mkInlineDatum (recordedDatumToData (NoRecordDatum facts))
    modifyIORef' (worldChain world) $ \held -> held{chainOutputs = Map.insert ref frozen (chainOutputs held)}
