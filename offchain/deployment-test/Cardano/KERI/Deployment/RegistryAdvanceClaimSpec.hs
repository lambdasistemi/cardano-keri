{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceClaimSpec
Description : the registry advance command over a claimed and a suspended checkpoint

The command is run whole through its entry point over a deployed registry of the attested generation with a fault
bound. The checkpoint is brought under a claim, or suspended, by the builders' own transactions, each accepted by the
ledger's script evaluation and accepted by the chain before the command runs, so the history the command reads holds
them. What the command submits is evaluated by the same ledger evaluation: a write that only records would accept
anything.

Every export holds more than one rotation later than the checkpoint, so a command that took the last one, or searched
for the claimed one, is seen. The rotations reveal the same keys again, so each of them opens the checkpoint's
commitment. This shows the command's entry point over a recorded session, not the packaged binary and not a run on a
chain.
-}
module Cardano.KERI.Deployment.RegistryAdvanceClaimSpec (
    spec,
    Claimed (..),
    State (..),
    Prepared (..),
    Run (..),
    Ran (..),
    Moved (..),
    Command,
    claimant,
    claimedFirst,
    claimedSecond,
    first',
    second',
    sibling,
    afterSibling,
    prepare,
    prepareFor,
    plainly,
    ranWith,
    advanceCommand,
    liftCommand,
    movedBy,
    refusedUnbuilt,
    refusedByTheEvaluation,
    signerAsked,
    termsOf,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity (..))
import Cardano.KERI.Deployment.KEL (RotationExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.LedgerEvaluation (Answers, accepts)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (Loaded (..), RegistryRuntime (..), loadDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Lift (runRegistryLiftWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Register (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    settleAttested,
    suspendAttested,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), RegistryReferences (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, base, outputWith, rotates, successorOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), noSessionProvider, providerOver, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolverWith, worldToken)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..))
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Alonzo.Plutus.Evaluate (TransactionScriptFailure (UnknownTxIn))
import Cardano.Ledger.Api.Scripts.Data (Datum (NoDatum))
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (feeTxBodyL, inputsTxBodyL, outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (KeyHash (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult, SlotNo (..))
import Cardano.Node.Client.Submitter qualified as Submitter
import Control.Monad (foldM)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Lens.Micro ((^.))
import Numeric.Natural (Natural)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (LedgerProvider (..))
import Singular.State.Assemble (inlineDatumOf)
import System.Directory (createDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (hPutStrLn, stderr)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The rotations of the identifier: each reveals keys of the same commitments
-- ---------------------------------------------------------------------------

again :: [Word8] -> Made -> Int -> Made
again keys previous sn = rotates previous sn keys keys [0x20 .. 0x24]

-- | The first rotation after the inception and the one after it.
first', second' :: Made
first' = again [0x20, 0x21] base 1
second' = again [0x20, 0x21] first' 2

-- | A rotation at the number of 'first'' with another digest, and the one after it.
sibling, afterSibling :: Made
sibling = again [0x20, 0x22] base 1
afterSibling = again [0x20, 0x21] sibling 2

-- ---------------------------------------------------------------------------
-- A registry whose checkpoint is claimed or suspended by the builders
-- ---------------------------------------------------------------------------

-- | Which rotation a claim names, and the rotations of the identifier's log between the inception and it.
data Claimed = Claimed [Made] Made

claimedFirst, claimedSecond :: Claimed
claimedFirst = Claimed [] first'
claimedSecond = Claimed [first'] second'

data State = Unclaimed | UnderClaim | Suspended

data Prepared = Prepared
    { preparedWorld :: World
    , preparedDeployment :: RegistryDeployment
    , preparedLive :: CheckpointDatumV2
    -- ^ the facts of the checkpoint the fold delivered
    , preparedLiveCoin :: Integer
    -- ^ what that checkpoint held
    , preparedSpent :: (TxIn, Integer)
    -- ^ the checkpoint the command finds, and what it holds
    , preparedNamed :: CheckpointDatumV2
    -- ^ the facts an advance from the fold's checkpoint to the claimed rotation writes
    }

claimant :: Addr
claimant = Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x44))))) StakeRefNull

claimFrom, claimTo :: Integer
claimFrom = 10_000
claimTo = 10_100

-- | The instant the ledger evaluation gives a slot.
instantOf :: Integer -> Integer
instantOf slot = (1_700_000_000 + slot - 1_000) * 1_000

prepare :: State -> Claimed -> IO Prepared
prepare = prepareFor claimant

-- | The same registry, the claim naming the address given.
prepareFor :: Addr -> State -> Claimed -> IO Prepared
prepareFor suspender state (Claimed between named) = do
    world <- newJointWorld 1 1_000
    let runtime = runtimeOf noFaults world
        deployed = worldDeployed world
        bound = riMaxEquivocators (deployedIdentity deployed)
    opening <- either fail pure (parseInceptionExport (stream [base]))
    booked <- registerRegistration runtime (const (pure ())) (registerRequestOf world opening) >>= either (fail . show) pure
    _ <- foldedOrFail world (registeredOutput booked)
    loaded <- loadDeployment runtime (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed) >>= either (fail . show) pure
    let deployment = loadedDeployment loaded
    (fact, change) <- maybe (fail "the registry has no attestation policies") pure (loadedPolicyReferences loaded)
    let checkpointRef = txInOfReference (scriptOutput (recordCheckpoint (deployedRecord deployed)))
    checkpointScript <- outputAt world checkpointRef
    (liveRef, liveOut) <-
        checkpointHolding world (TE.encodeUtf8 aid) >>= \case
            [one] -> pure one
            other -> fail ("the fold left " <> show (length other) <> " checkpoints")
    live <- case inlineDatumOf liveOut >>= recordedDatumFromData of
        Just (NoRecordDatum facts) -> pure facts
        other -> fail ("the fold left no ordinary checkpoint: " <> show other)
    -- the datum an advance to each rotation of the log would write, one after the other
    let planned (written, facts) next = do
            (move, export) <- plan bound world liveRef facts written next
            successor <- successorOf move
            pure (move, export, successor)
    (written, facts) <-
        foldM
            (\(written, facts) next -> planned (written, facts) next >>= \(_, _, successor) -> pure (written <> [next], successor))
            ([base], live)
            between
    (move, export, successor) <- planned (written, facts) named
    params <- Evaluation.parameters
    let references = AttestedReferences (checkpointRef, checkpointScript) fact change (Just (referenceConfiguration (loadedReferences loaded))) (loadedClaimReference loaded)
        terms = registryCheckpointTerms (deploymentTerms deployment)
        claim =
            SuspensionClaim
                { scSuspender = serialiseAddr suspender
                , scSn = lvSn successor
                , scDigest = blake2b_256 (aeEventBytes (rotationEvidence export))
                , scOpenedAt = instantOf claimTo
                , scStake = claimStake (termsClaim terms)
                }
        suspendMove =
            move
                { moveSpent = (liveRef, liveOut)
                , moveSuccessor = recordedDatumToData (CheckpointClaimedDatum live claim)
                }
    let claimIt = do
            payer <- walletPayer world
            (suspendTx, _) <-
                built $
                    suspendAttested
                        params
                        deployment
                        references
                        payer
                        suspendMove
                        (recordedDatumToData (NoRecordDatum (oneEpochAfter live successor)))
                        (SlotNo (fromInteger claimFrom), SlotNo (fromInteger claimTo))
                        Map.empty
            land world suspendTx
            pure (TxIn (txIdTx suspendTx) (TxIx 0))
        settleIt claimedRef = do
            claimedOut <- outputAt world claimedRef
            settler <- walletPayer world
            let settleFrom = claimTo + claimWindowMilliseconds (termsClaim terms) `div` 1_000
                settleMove =
                    move
                        { moveSpent = (claimedRef, claimedOut)
                        , moveSuccessor = recordedDatumToData (CheckpointSuspendedDatum live (RecordedRotation (scSn claim) (scDigest claim)))
                        }
            (settleTx, _) <- built (settleAttested params deployment references settler settleMove (SlotNo (fromInteger settleFrom)) Nothing Map.empty)
            land world settleTx
            pure (TxIn (txIdTx settleTx) (TxIx 0))
    spentRef' <- case state of
        Unclaimed -> pure liveRef
        UnderClaim -> claimIt
        Suspended -> claimIt >>= settleIt
    spentOut <- outputAt world spentRef'
    let Coin liveCoin = liveOut ^. coinTxOutL
        Coin spentCoin = spentOut ^. coinTxOutL
    pure (Prepared world deployment live liveCoin (spentRef', spentCoin) (oneEpochAfter live successor))

-- | The second facts, at the epoch one advance of the first would write.
oneEpochAfter :: CheckpointDatumV2 -> CheckpointDatumV2 -> CheckpointDatumV2
oneEpochAfter (CheckpointLive{lvEpoch = epoch}) successor@CheckpointLive{} = successor{lvEpoch = epoch + 1}
oneEpochAfter _ successor = successor

-- | What the planner makes of the next event of the log over the facts given, written by the events before it.
plan :: Maybe Natural -> World -> TxIn -> CheckpointDatumV2 -> [Made] -> Made -> IO (CheckpointMove, RotationExport)
plan bound world ref facts written next =
    either (fail . show) pure $
        planAdvanceFor bound (stream (written <> [next])) (map madeEvent written) walletAddress (ref, outputWith world facts)

outputAt :: World -> TxIn -> IO (TxOut ConwayEra)
outputAt world ref = do
    chain <- readIORef (worldChain world)
    maybe (fail ("the chain holds no " <> show ref)) pure (Map.lookup ref (chainOutputs chain))

walletPayer :: World -> IO Payer
walletPayer world = do
    chain <- readIORef (worldChain world)
    let funds = [held | held@(_, out) <- Map.toList (chainOutputs chain), out ^. addrTxOutL == walletAddress]
    pure (Payer walletAddress funds singularFundingRules)

-- | Put a builder's transaction on the chain, after the ledger's script evaluation accepted it.
land :: World -> ConwayTx -> IO ()
land world tx = do
    params <- Evaluation.parameters
    chain <- readIORef (worldChain world)
    Evaluation.evaluated params (chainOutputs chain) tx `shouldSatisfy` accepts
    trSubmit (rtTransactions (runtimeOf noFaults world)) tx >>= \case
        Submitter.Submitted _ -> pure ()
        Submitter.Rejected reason -> fail ("the chain refused a builder's transaction: " <> show reason)

-- ---------------------------------------------------------------------------
-- The command over it
-- ---------------------------------------------------------------------------

-- | A transaction the command asked the node to evaluate, and what the ledger answered.
data Judged = Judged ConwayTx Answers

-- | The line the signer's hook prints when a transaction is handed to it.
signerAsked :: String
signerAsked = "the signer is asked"

-- | A runtime whose node evaluates with the ledger's script evaluation, recording each answer.
judging :: IORef [Judged] -> World -> RegistryRuntime
judging asked world =
    base'
        { rtTransactions =
            transactions
                { trQueryProtocolParams = Evaluation.parameters
                , trSign = \tx -> hPutStrLn stderr signerAsked >> trSign transactions tx
                , trEvaluate = evaluate
                , trForesee = const evaluate
                }
        }
  where
    base' = runtimeOf noFaults world
    transactions = rtTransactions base'
    evaluate tx = do
        params <- Evaluation.parameters
        chain <- readIORef (worldChain world)
        let utxo = chainOutputs chain
        modifyIORef' asked (<> [Judged tx (Evaluation.evaluated params utxo tx)])
        pure (Evaluation.measuredBudgets params utxo tx)

-- | The chain's outputs and the transactions it accepted, as the session the command reads history from.
recorded :: World -> LedgerProvider NoWitness IO
recorded world =
    LedgerProvider
        { acquire = \binding use -> do
            chain <- readIORef (worldChain world)
            txs <- accepted world
            session <- sessionOf (runtimeOf noFaults world) chain txs
            acquire (providerOver session) binding use
        , submitTx = \_ _ -> fail "a transaction was submitted through the provider"
        }

data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranSaid :: String
    , ranJudged :: [Judged]
    }

-- | A registry command that moves a checkpoint by a rotation.
type Command = RegistryResolver -> RegistryWriter -> RegistryAdvanceSettings -> IO ()

advanceCommand, liftCommand :: Command
advanceCommand = runRegistryAdvanceWith
liftCommand = runRegistryLiftWith

{- | How a command is run over a prepared checkpoint: who signs, what it reads the history from, and what is made of
the evaluation's answers.
-}
data Run = Run
    { runSigner :: Signer
    , runHistory :: World -> LedgerProvider NoWitness IO
    , runAnswers :: EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
    }

plainly :: Run
plainly = Run (SignerKeyFile testKeyFile) recorded id

-- | A runtime whose evaluation answers what is made of the answers of the one given.
answering :: (EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra) -> RegistryRuntime -> RegistryRuntime
answering made runtime =
    runtime
        { rtTransactions =
            transactions
                { trEvaluate = fmap made . trEvaluate transactions
                , trForesee = \known -> fmap made . trForesee transactions known
                }
        }
  where
    transactions = rtTransactions runtime

ranWith :: Command -> Run -> Prepared -> [Made] -> IO Ran
ranWith command run prepared log' = withSystemTempDirectory "advance-claim" $ \scratch -> do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let world = preparedWorld prepared
        work = scratch </> "work"
        exportFile = scratch </> "rotation.cesr"
    createDirectory work
    BS.writeFile exportFile (stream (base : log'))
    asked <- newIORef []
    let script _ use = use (Provided (answering (runAnswers run) (judging asked world)) (runHistory run world)) walletAddress
        settings =
            RegistryAdvanceSettings
                { raProvider = testProvider 42
                , raBlueprint = blueprint
                , raSigner = runSigner run
                , raConfirmTimeout = Nothing
                , raTrace = noTraceRequest
                , raRegistry = worldToken world
                , raAid = aid
                , raRotationExport = exportFile
                }
    (code, out, err) <- withCurrentDirectory work (runCaptured (command (worldResolverWith id world) (scriptedFoldWriter script) settings))
    Ran code out (out <> err) <$> readIORef asked

-- ---------------------------------------------------------------------------
-- What is asked of it
-- ---------------------------------------------------------------------------

-- | The command refuses in the words given: nothing is built, the signer is not asked and nothing is sent.
refusedUnbuilt :: Command -> Prepared -> [Made] -> String -> IO ()
refusedUnbuilt command = refusedUnbuiltBy (ranWith command plainly)

refusedUnbuiltBy :: (Prepared -> [Made] -> IO Ran) -> Prepared -> [Made] -> String -> IO ()
refusedUnbuiltBy run prepared log' said = do
    let world = preparedWorld prepared
    sentBefore <- submissionsMade world
    ran <- run prepared log'
    ranCode ran `shouldBe` exitCodeOf ClientRefusal
    ranSaid ran `shouldContain` said
    (length (ranJudged ran), signerAsked `isInfixOf` ranSaid ran) `shouldBe` (0, False)
    submissionsMade world `shouldReturn` sentBefore

{- | The command's transaction is refused by the evaluation: the refusal is said as the other commands say it, the marks
that keep the provider's words from being reworded reach neither the receipt nor either output, and nothing is sent.
-}
refusedByTheEvaluation :: Command -> String -> Prepared -> IO ()
refusedByTheEvaluation command verb prepared = do
    let world = preparedWorld prepared
        refusing = plainly{runAnswers = Map.map (const (Left (UnknownTxIn (fst (preparedSpent prepared)))))}
    sentBefore <- submissionsMade world
    ran <- ranWith command refusing prepared [first']
    (ranCode ran, ("the local evaluation refused the " <> verb) `isInfixOf` ranSaid ran) `shouldBe` (exitCodeOf ClientRefusal, True)
    filter (`elem` ("\xE000\xE001" :: String)) (ranSaid ran) `shouldBe` ""
    submissionsMade world `shouldReturn` sentBefore

-- | The advance over a suspended checkpoint is refused with the command that lifts it.
suspendedRefused :: Run -> Claimed -> [Made] -> Integer -> IO ()
suspendedRefused run claim log' suspendedOn = do
    prepared <- prepare Suspended claim
    refusedUnbuiltBy
        (ranWith advanceCommand run)
        prepared
        log'
        ( "checkpoint-suspended: checkpoint "
            <> renderTxIn (fst (preparedSpent prepared))
            <> " is suspended on the rotation to sequence number "
            <> show suspendedOn
            <> "; to bring it back use ckeri registry lift"
        )

-- | What the settled transaction of an accepted advance moves.
data Moved = Moved
    { movedPayee :: (Addr, Integer)
    -- ^ who the second output pays, and how much
    , movedDonation :: Integer
    , movedByPayer :: Integer
    -- ^ what the payer's inputs hold beyond what comes back as change and the fee
    , movedSuccessor :: (Maybe RecordedDatum, Integer)
    }
    deriving (Show, Eq)

accepted' :: State -> Claimed -> [Made] -> IO (Prepared, Moved)
accepted' state claim log' = do
    prepared <- prepare state claim
    (_, moved) <- movedBy advanceCommand prepared log'
    pure (prepared, moved)

-- | Run a command that is accepted, and what its one transaction moves.
movedBy :: Command -> Prepared -> [Made] -> IO (Ran, Moved)
movedBy command prepared log' = do
    let world = preparedWorld prepared
    sentBefore <- submissionsMade world
    utxo <- chainOutputs <$> readIORef (worldChain world)
    ran <- ranWith command plainly prepared log'
    ranCode ran `shouldBe` ExitSuccess
    submissionsMade world `shouldReturn` (sentBefore + 1)
    txs <- accepted world
    let tx = last txs
    params <- Evaluation.parameters
    Evaluation.evaluated params utxo tx `shouldSatisfy` accepts
    let inputs = Set.toList (tx ^. bodyTxL . inputsTxBodyL)
        spentRef' = fst (preparedSpent prepared)
        coinsOf out = let Coin c = out ^. coinTxOutL in c
        fromPayer = sum [coinsOf out | ref <- inputs, ref /= spentRef', Just out <- [Map.lookup ref utxo]]
        Coin fee = tx ^. bodyTxL . feeTxBodyL
        Coin donation = tx ^. bodyTxL . treasuryDonationTxBodyL
    spentRef' `shouldSatisfy` (`elem` inputs)
    case toList (tx ^. bodyTxL . outputsTxBodyL) of
        (successor : payee : change) -> do
            payee ^. datumTxOutL `shouldSatisfy` (/= NoDatum)
            pure
                ( ran
                , Moved
                    { movedPayee = (payee ^. addrTxOutL, coinsOf payee)
                    , movedDonation = donation
                    , movedByPayer = fromPayer - sum (map coinsOf change) - fee
                    , movedSuccessor = (inlineDatumOf successor >>= recordedDatumFromData, coinsOf successor)
                    }
                )
        other -> fail ("the command made " <> show (length other) <> " outputs")

-- | The terms the registry was deployed under, and the premium the fold's checkpoint can pay.
termsOf :: Prepared -> (CheckpointTerms, Integer)
termsOf prepared =
    let terms = deploymentTerms (preparedDeployment prepared)
        checkpoint = registryCheckpointTerms terms
        floor' = registryMinimumAda terms + termsDeposit checkpoint + termsFreezeBond checkpoint
     in (checkpoint, preparedLiveCoin prepared - floor')

-- | The ordinary facts an advance to the first rotation writes over the checkpoint the fold delivered.
rotatedOnce :: Prepared -> IO CheckpointDatumV2
rotatedOnce prepared = do
    let world = preparedWorld prepared
        bound = riMaxEquivocators (deployedIdentity (worldDeployed world))
    (move, _) <- plan bound world (fst (preparedSpent prepared)) (preparedLive prepared) [base] first'
    successorOf move

spec :: Spec
spec = describe "the registry advance command over a claimed and a suspended checkpoint" $ do
    describe "a claimed checkpoint" $ do
        it "is advanced by the claimed rotation, the next of the export: the claim is refuted" $ do
            (prepared, moved) <- accepted' UnderClaim claimedFirst [first', second']
            rotated <- rotatedOnce prepared
            let (terms, pool) = termsOf prepared
                premium = termsPremium terms
                stake = claimStake (termsClaim terms)
                treasury = claimRefutedTreasuryAmount (termsClaim terms)
            pool `shouldSatisfy` (>= premium)
            lvSn rotated `shouldBe` 1
            snd (preparedSpent prepared) `shouldBe` (preparedLiveCoin prepared + stake)
            moved
                `shouldBe` Moved
                    { movedPayee = (walletAddress, premium + stake - treasury)
                    , movedDonation = treasury
                    , movedByPayer = 0
                    , movedSuccessor = (Just (NoRecordDatum rotated), preparedLiveCoin prepared - premium)
                    }
        it "refutes it also by another valid rotation that comes before the claimed one" $ do
            (prepared, moved) <- accepted' UnderClaim claimedSecond [first', second']
            rotated <- rotatedOnce prepared
            let (terms, pool) = termsOf prepared
                premium = termsPremium terms
                stake = claimStake (termsClaim terms)
                treasury = claimRefutedTreasuryAmount (termsClaim terms)
            pool `shouldSatisfy` (>= premium)
            moved
                `shouldBe` Moved
                    { movedPayee = (walletAddress, premium + stake - treasury)
                    , movedDonation = treasury
                    , movedByPayer = 0
                    , movedSuccessor = (Just (NoRecordDatum rotated), preparedLiveCoin prepared - premium)
                    }
        it "refuses by name a sibling at the claimed number, and builds nothing" $ do
            prepared <- prepare UnderClaim claimedFirst
            refusedUnbuilt
                advanceCommand
                prepared
                [sibling, afterSibling]
                "rotation-is-another: a claim is open for another rotation to sequence number 1, and this registry accepts only that one, or one with a lower number"
            -- the same export is accepted when the claim names the sibling, so what was refused is the event, not the export
            named <- prepare UnderClaim (Claimed [] sibling)
            sentBefore <- submissionsMade (preparedWorld named)
            ran <- ranWith advanceCommand plainly named [sibling, afterSibling]
            ranCode ran `shouldBe` ExitSuccess
            submissionsMade (preparedWorld named) `shouldReturn` (sentBefore + 1)
        it "says an evaluation's refusal in the provider's words, with no mark, and sends nothing" $
            prepare UnderClaim claimedFirst >>= refusedByTheEvaluation advanceCommand "advance"
    describe "a suspended checkpoint" $ do
        it "is not advanced by the settled rotation: the command names lift" $
            suspendedRefused plainly claimedFirst [first', second'] 1
        it "is not advanced when another valid rotation comes before the settled one" $
            suspendedRefused plainly claimedSecond [first', second'] 2
        it "is not advanced when a sibling at the settled number comes, then a later one" $
            suspendedRefused plainly claimedFirst [sibling, afterSibling] 1
        it "is refused before its history is read" $
            suspendedRefused plainly{runHistory = const noSessionProvider} claimedFirst [first', second'] 1
