{-# LANGUAGE LambdaCase #-}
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
module Cardano.KERI.Deployment.RegistryClaimCommandSpec (
    spec,
    claimTermsOf,
    claimsHeld,
    heldClaim,
    prepareOtherTerms,
    replaced,
    timed,
    unreachable,
    walletHolding,
) where

import Cardano.Crypto.Hash (hashFromBytes)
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
import Cardano.KERI.Deployment.RegistryClaimSpec (claimable, claimableRotation, evaluatorTime)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (receiptField)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), loadBlueprint)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, coinTxOutL, datumTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (KeyHash (..))
import Control.Exception (throwIO)
import Control.Monad (forM_, when)
import Data.ByteString qualified as BS
import Data.IORef (modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (elemIndex, find, findIndex, isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, isJust, listToMaybe, mapMaybe)
import Data.Text qualified as T
import Lens.Micro ((&), (.~), (^.))
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.LedgerProvider (ReadFailure (..))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf, usualSpan)
import System.Directory (doesFileExist)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (Handle, IOMode (WriteMode), hClose, hFlush, hGetContents', hPutStrLn, stderr, withFile)
import System.IO.Temp (withSystemTempDirectory)
import System.Process (CreateProcess (..), StdStream (..), createPipe, createProcess, proc, readCreateProcessWithExitCode, waitForProcess)
import Test.Hspec

-- | The rotation with the receipts the registry asks for, and the same rotation with none.
receipted, unreceipted :: Made
receipted = claimable [0x70, 0x71, 0x72]
unreceipted = claimable []

-- | The command asking the person given, with or without @--yes@.
claimBy :: Asking -> Bool -> Command
claimBy = claimTelling onErrorOutput

-- | The same, saying what it says before it signs through the writer given.
claimTelling :: (String -> IO ()) -> Asking -> Bool -> Command
claimTelling tell person yes resolver writer settings =
    runRegistryClaimAsking person tell resolver writer RegistryClaimSettings{rcRotation = settings, rcYes = yes}

-- | A line on the error output.
onErrorOutput :: String -> IO ()
onErrorOutput line = hPutStrLn stderr line >> hFlush stderr

-- | An error output that stops taking lines at the first one that holds the words given, and takes none after it.
failingAt :: String -> IO (String -> IO ())
failingAt words' = do
    broken <- newIORef False
    pure $ \line -> do
        when (words' `isInfixOf` line) (writeIORef broken True)
        readIORef broken >>= \case
            True -> ioError (userError "no space left on device")
            False -> onErrorOutput line

-- | What a claim says when what it costs could not be said.
costNotShown :: String
costNotShown = "ckeri: what the claim costs could not be shown on the error output, so no claim was opened"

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

-- | The claims the chain holds.
claimsHeld :: Prepared -> IO [SuspensionClaim]
claimsHeld prepared = do
    chain <- readIORef (worldChain (preparedWorld prepared))
    pure [claim | out <- Map.elems (chainOutputs chain), Just (CheckpointClaimedDatum _ claim) <- [inlineDatumOf out >>= recordedDatumFromData]]

-- | The one claim the chain holds.
heldClaim :: Prepared -> IO SuspensionClaim
heldClaim prepared =
    claimsHeld prepared >>= \case
        [claim] -> pure claim
        other -> fail ("the chain holds " <> show (length other) <> " claims")

-- | A claim of somebody else, of the rotation to sequence number 1.
anothers :: SuspensionClaim
anothers =
    SuspensionClaim
        { scSuspender = serialiseAddr (Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x55))))) StakeRefNull)
        , scSn = 1
        , scDigest = BS.replicate 32 0x55
        , scOpenedAt = 1_700_000_000_000
        , scStake = 22_000_000
        }

-- | The text with each occurrence of the one word given as the other.
replaced :: String -> String -> String -> String
replaced word other = T.unpack . T.replace (T.pack word) (T.pack other) . T.pack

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

-- | The prepared registry whose claims have the window given, in milliseconds, and a stake and treasury part of their own.
prepareOtherTerms :: Integer -> State -> IO Prepared
prepareOtherTerms window state = prepareOver otherWorld claimant state claimedFirst
  where
    otherWorld = do
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
        let checkpoint = registryCheckpointTerms testTerms
            claim = releaseClaimTerms{claimWindowMilliseconds = window, claimStake = 30_000_000, claimRefutedTreasuryAmount = 10_000_000}
        newWorldWith testTerms{registryMaxEquivocators = Just 1, registryCheckpointTerms = checkpoint{termsClaim = claim}} blueprint 1_000

-- | The lines of the question, given the amounts, the time it foretells and what it says of the receipts.
questionLines :: Amounts -> String -> String -> [String]
questionLines (Amounts stake paid treasury refuter) time lastLine =
    [ "ckeri: a claim on " <> T.unpack aid <> " at sequence number 0, for the rotation to 1"
    , "ckeri: it locks " <> stake <> " ADA of your wallet"
    , "ckeri: if nobody refutes it, it can be settled from about " <> time <> ", and you are paid " <> paid <> " ADA"
    , "ckeri: " <> whatRefutes <> "; you then lose the " <> stake <> " ADA: " <> treasury <> " to the treasury, " <> refuter <> " to whoever refutes it"
    , lastLine
    ]

-- | What refutes a claim, on a registry of the contracts of these sources and on one of release 0.15.0.
whatRefutes, whatRefutedEarlier :: String
whatRefutes = "any rotation this registry would accept without the claim refutes it, whatever its number, once it has the receipts an advance asks for"
whatRefutedEarlier = "the claimed rotation, or one with a lower sequence number, refutes it once it has the receipts an advance asks for"

withReceipts, withoutReceipts :: String
withReceipts = "ckeri: this rotation has its receipts, so anyone can refute the claim; to move the checkpoint use ckeri registry advance"
withoutReceipts = lacking ownThreshold

-- | What is said of a rotation an advance would refuse for its receipts, in the words of that refusal.
lacking :: String -> String
lacking refusal =
    "ckeri: the file lacks receipts that ckeri registry advance asks for ("
        <> refusal
        <> "); ask the witnesses that still run first, those the checkpoint knows and those the rotation names: with enough receipts the rotation can be advanced, and also refutes this claim"

-- | The two refusals of receipts: of the rotation's own threshold, and of the predecessor's witnesses.
ownThreshold, predecessorShort :: String
ownThreshold = "receipt-quorum: the witnesses' receipts verified are fewer than the rotation's threshold"
predecessorShort = "joint-witness: rotation 1 requires 3 distinct predecessor receipts; verified 2"

-- | The prepared registry that asks the predecessor's receipts: a fault bound of one, and the release's claim terms.
prepareProtected :: State -> IO Prepared
prepareProtected state = prepareOver protectedWorld claimant state claimedFirst
  where
    protectedWorld = do
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
        newWorldWith testTerms{registryMaxEquivocators = Just 1} blueprint 1_000

{- | The case of the finding: the three retained witnesses have receipted and the added fourth has not, and the
rotation asks four receipts of its own witnesses.
-}
fourthUnreceipted :: Made
fourthUnreceipted = rotation (claimableRotation [0x70, 0x71, 0x72]){rotAdds = [0x73], rotToad = 4}

theQuestion :: String
theQuestion = "Open the claim? [y/N]"

-- | The lines appear in what was said, in this order, before the signer is asked.
saysBeforeSigning :: Ran -> [String] -> Expectation
saysBeforeSigning ran wanted = do
    let said = lines (ranSaid ran)
        position line = elemIndex line said
        signer = findIndex (signerAsked `isInfixOf`) said
    map (isJust . position) wanted `shouldBe` map (const True) wanted
    let places = mapMaybe position wanted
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
        it "says of a registry of release 0.15.0 that the claimed rotation or an earlier one refutes it" $ do
            prepared <- prepareFrom releasedContracts claimant Unclaimed claimedFirst
            time <- foretold prepared
            (person, _) <- answering (Just "y")
            ran <- claimed person False prepared unreceipted
            ranCode ran `shouldBe` ExitSuccess
            saysBeforeSigning ran (map (replaced whatRefutes whatRefutedEarlier) (questionLines releaseAmounts time withoutReceipts))
        it "reads the time and the amounts from the registry's terms, not from the release's" $ do
            prepared <- prepareOtherTerms 40_000 Unclaimed
            time <- foretold prepared
            (person, _) <- answering (Just "y")
            ran <- claimed person False prepared unreceipted
            saysBeforeSigning ran (questionLines otherAmounts time withoutReceipts)
            receiptField "claim-stake" (ranOut ran) `shouldBe` Just "30000000"
    describe "the receipts it says are missing, on a registry that asks the predecessor's" $ do
        forM_ [("the rotation's own threshold, when the added witness has not receipted", fourthUnreceipted, ownThreshold), ("the predecessor's, when too few of them have receipted", claimable [0x70, 0x71], predecessorShort)] $ \(what, made, refusal) ->
            it ("names " <> what) $ do
                prepared <- prepareProtected Unclaimed
                ran <- claimed nobody True prepared made
                ranCode ran `shouldBe` ExitSuccess
                filter ("ckeri: the file" `isPrefixOf`) (lines (ranSaid ran)) `shouldBe` [lacking refusal]
                receiptField "rotation-receipts" (ranOut ran) `shouldBe` Just "missing"
    describe "what the claim costs could not be shown" $ do
        forM_ [("the first line of all", "not for mainnet"), ("the first cost line", "a claim on "), ("a later cost line", "if nobody refutes it")] $ \(which, from) ->
            forM_ [("with nobody at a terminal", False, False), ("with --yes", True, False), ("at a terminal", False, True)] $ \(how, yes, terminal) ->
                it ("opens no claim when " <> which <> " cannot be written, " <> how) $ do
                    prepared <- prepare Unclaimed claimedFirst
                    (present, asked) <- answering (Just "yes")
                    tell <- failingAt from
                    refusedUnbuiltBy
                        (\checkpoint log' -> ranWith (claimTelling tell (if terminal then present else nobody) yes) (timed checkpoint) checkpoint log')
                        prepared
                        [unreceipted]
                        costNotShown
                    asked `shouldReturn` []
                    claimsHeld prepared `shouldReturn` []
        it "says it as a claim that was not made" $ do
            prepared <- prepare Unclaimed claimedFirst
            tell <- failingAt "a claim on "
            ran <- ranWith (claimTelling tell nobody True) (timed prepared) prepared [unreceipted]
            receiptField "outcome" (ranOut ran) `shouldBe` Just "client-refusal"
            receiptField "reason" (ranOut ran) `shouldSatisfy` maybe False (\reason -> "not-claimed: " `isInfixOf` reason && costNotShown `isInfixOf` reason)
        -- the write that puts a body in a bundle is not this harness's: what shows here is whether a body was built
        forM_ [("builds a body for the bundle when the lines can be written", Nothing, True), ("builds none when a cost line cannot be", Just "a claim on ", False)] $ \(what, from, built) ->
            it ("with a bundle to sign outside " <> what) $ do
                prepared <- prepare Unclaimed claimedFirst
                tell <- maybe (pure onErrorOutput) failingAt from
                let outside = (timed prepared){runSigner = SignerExternal (T.pack (renderAddress walletAddress)) "claim.bundle"}
                ran <- ranWith (claimTelling tell nobody False) outside prepared [unreceipted]
                ranCode ran `shouldBe` if built then ExitSuccess else exitCodeOf ClientRefusal
                null (ranJudged ran) `shouldBe` not built
    describe "the built command with an error output that takes nothing" $ do
        it "says why no claim was opened, in its receipt, when the disk is full" $
            withFile "/dev/full" WriteMode $
                \full -> noClaimSaidOver full
        it "says why no claim was opened, in its receipt, when the reader of the pipe is gone" $ do
            (readEnd, writeEnd) <- createPipe
            hClose readEnd
            noClaimSaidOver writeEnd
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
        it "reports the time of the body it sent, not the time it told when it asked" $ do
            prepared <- prepare Unclaimed claimedFirst
            told <- foretold prepared
            let later = modifyIORef' (worldTip (preparedWorld prepared)) (+ 600) >> pure (Just "y")
            ran <- claimed (Asking (pure True) (const later) 0) False prepared unreceipted
            ranCode ran `shouldBe` ExitSuccess
            claim <- heldClaim prepared
            let from = renderInstantUtc (scOpenedAt claim + claimWindowMilliseconds (claimTermsOf prepared))
            receiptField "settle-from" (ranOut ran) `shouldBe` Just from
            from `shouldNotBe` told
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
                    <> renderTxIn (fst (preparedSpent prepared))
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
                ("checkpoint-suspended: checkpoint " <> renderTxIn (fst (preparedSpent prepared)) <> " is already suspended, on the rotation to sequence number 1; ckeri registry lift ends that")
        it "frozen: says that no claim can be opened on it" $ do
            prepared <- prepare Unclaimed claimedFirst
            freeze prepared
            refusedUnbuiltBy
                (ranWith (claimBy nobody True) (timed prepared))
                prepared
                [first']
                ("checkpoint-frozen: checkpoint " <> renderTxIn (fst (preparedSpent prepared)) <> " is frozen and holds no freeze bond, so no claim can be opened on it")
        it "is never asked about" $ do
            prepared <- prepare UnderClaim claimedFirst
            (person, asked) <- answering (Just "y")
            ran <- claimed person False prepared first'
            ranCode ran `shouldBe` exitCodeOf ClientRefusal
            asked `shouldReturn` []
    describe "a wallet, a provider or a chain that stops the claim" $ do
        forM_ [("over the contracts of these sources", currentContracts), ("over those of release 0.15.0", releasedContracts)] $ \(which, contracts) ->
            it ("says what a wallet below the stake lacks " <> which <> ", and signs and sends nothing") $ do
                prepared <- prepareFrom contracts claimant Unclaimed claimedFirst
                walletHolding 10_000_000 prepared
                sent <- submissionsMade (preparedWorld prepared)
                ran <- claimed nobody True prepared unreceipted
                ranCode ran `shouldBe` exitCodeOf ClientRefusal
                ranSaid ran `shouldContain` "the claim locks 22 ADA beside the fee"
                ranSaid ran `shouldContain` "nothing was submitted; nothing was spent"
                signerAsked `isInfixOf` ranSaid ran `shouldBe` False
                submissionsMade (preparedWorld prepared) `shouldReturn` sent
        it "ends as advance does when the provider cannot be read: exit 12, in the same words" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- ranWith (claimBy nobody True) (unreachable prepared) prepared [unreceipted]
            advanced <- ranWith advanceCommand (unreachable prepared) prepared [first']
            ranCode ran `shouldBe` exitCodeOf NodeUnavailable
            let reason = receiptField "reason" . ranOut
            reason ran `shouldSatisfy` maybe False ("connection refused" `isInfixOf`)
            reason ran `shouldBe` fmap (replaced "advance" "claim") (reason advanced)
        forM_ [("an advance of the controller", NoRecordDatum . preparedNamed), ("another claim", \prepared -> CheckpointClaimedDatum (preparedLive prepared) anothers)] $ \(what, datum) ->
            it ("locks nothing and names no loss when " <> what <> " spends the checkpoint first") $ do
                prepared <- prepare Unclaimed claimedFirst
                ran <- ranWith (claimBy nobody True) (beforeSending (movedTo (datum prepared) prepared) (timed prepared)) prepared [unreceipted]
                ranCode ran `shouldNotBe` ExitSuccess
                ranSaid ran `shouldNotContain` "is spent"
                ranSaid ran `shouldNotContain` "were spent"
                saysItMayHaveMoved ran
                claim <- claimsHeld prepared
                map scSuspender claim `shouldNotContain` [serialiseAddr walletAddress]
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

{- | The built @ckeri@ asked for a claim with the error output given: it ends as a claim that was not made, says why in
the receipt it prints, and writes no bundle. It ends before it reads the chain, so no provider stands behind the
address. With an error output that works the same line ends for another reason.
-}
noClaimSaidOver :: Handle -> Expectation
noClaimSaidOver broken = withSystemTempDirectory "claim-built" $ \folder -> do
    exe <- getEnv "KERI_CKERI_EXE"
    let line =
            ["registry", "claim", "--koios-url", "http://127.0.0.1:1", "--network-time", folder, "--network-magic", "42"]
                <> ["--blueprint", folder </> "none.json", "--state-token", replicate 56 'a' <> "." <> replicate 64 'b']
                <> ["--wallet-address", renderAddress walletAddress, "--bundle", folder </> "claim.bundle"]
                <> ["--aid", T.unpack aid, "--rotation-export", folder </> "none.cesr"]
        command = (proc exe line){cwd = Just folder, env = Just [("HOME", folder)]}
    (_, answered, said) <- readCreateProcessWithExitCode command ""
    said `shouldSatisfy` ("ckeri: not for mainnet" `isInfixOf`)
    filter (costNotShown `isInfixOf`) (lines answered <> lines said) `shouldBe` []
    (_, Just out, _, running) <- createProcess command{std_out = CreatePipe, std_err = UseHandle broken}
    printed <- hGetContents' out
    ended <- waitForProcess running
    ended `shouldBe` exitCodeOf ClientRefusal
    receiptField "outcome" printed `shouldBe` Just "client-refusal"
    receiptField "reason" printed `shouldSatisfy` maybe False (\reason -> "not-claimed: " `isInfixOf` reason && costNotShown `isInfixOf` reason)
    doesFileExist (folder </> "claim.bundle") `shouldReturn` False

-- | The wallet left with one output of this much, beside the outputs that hold a reference script.
walletHolding :: Integer -> Prepared -> IO ()
walletHolding lovelace prepared = do
    let world = preparedWorld prepared
        plain out = out ^. addrTxOutL == walletAddress && out ^. referenceScriptTxOutL == SNothing
    chain <- readIORef (worldChain world)
    (ref, out) <- maybe (fail "the wallet holds nothing") pure (find (plain . snd) (Map.toList (chainOutputs chain)))
    let only = out & coinTxOutL .~ Coin lovelace
    modifyIORef' (worldChain world) $ \held ->
        held{chainOutputs = Map.insert ref only (Map.filter (not . plain) (chainOutputs held))}

-- | A provider that fails at its backend on every read of the chain.
unreachable :: Prepared -> Run
unreachable prepared =
    (timed prepared)
        { runOver = \runtime ->
            let down = BackendReadFailure "connection refused"
             in runtime{rtUtxosAt = \_ -> throwIO down, rtOutputs = \_ -> throwIO down, rtObserve = throwIO down}
        }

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
