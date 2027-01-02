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
    firstInteraction,
    pastTheClaim,
    prepare,
    prepareFor,
    prepareOver,
    prepareFrom,
    currentContracts,
    releasedContracts,
    plainly,
    ranWith,
    evaluationRefusing,
    confirmationLost,
    drained,
    advanceCommand,
    liftCommand,
    movedBy,
    refusedUnbuilt,
    refusedUnbuiltBy,
    refusedByTheEvaluation,
    movedTo,
    beforeSending,
    saysItMayHaveMoved,
    lostTheRace,
    signerAsked,
    termsOf,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumFromData,
    recordedDatumToData,
 )
import Cardano.KERI.AID.Release (ClaimTerms (..), ReleaseIdentity (..))
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (RotationExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.LedgerEvaluation (Answers, accepts)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (Loaded (..), RegistryRuntime (..), ValidityEnd (..), loadDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings (..), runRegistryAdvanceWith)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter, renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Lift (runRegistryLiftWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Register (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    advanceAttested,
    settleAttested,
    suspendAttested,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), RegistryReferences (..))
import Cardano.KERI.Deployment.RegistryAdvanceSpec (aid, base, interacts, outputWith, rotates, successorOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryBookingCommandSpec (runCaptured)
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail, sessionOf)
import Cardano.KERI.Deployment.RegistryTestSupport (Provided (..), noSessionProvider, providerOver, scriptedFoldWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolverWith, worldToken)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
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
import Cardano.Ledger.Mary.Value (PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Cardano.Node.Client.Submitter qualified as Submitter
import Control.Exception (throwIO)
import Control.Monad (foldM, forM_)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import Numeric.Natural (Natural)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure (..), LedgerProvider (..), ReadFailure (..))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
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

-- | An interaction at the number of 'first\'', and the rotation after it: its number is past a claim of 'first\''.
firstInteraction, pastTheClaim :: Made
firstInteraction = interacts base 1 [0x10 .. 0x14]
pastTheClaim = again [0x20, 0x21] firstInteraction 2

{- | The variables that name the blueprint a registry is deployed from: these sources', whose registries let every
rotation they would take without a claim refute it, and release 0.15.0's, whose registries keep the earlier rule.
-}
currentContracts, releasedContracts :: String
currentContracts = "KERI_ATTESTED_BLUEPRINT"
releasedContracts = "KERI_RELEASED_BLUEPRINT"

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
    , preparedReferences :: AttestedReferences
    -- ^ the reference scripts and records a move of the checkpoint reads
    , preparedBlueprint :: String
    -- ^ the variable that names the blueprint the registry was deployed from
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
prepareFor = prepareOver (newJointWorld 1 1_000)

-- | The same over a registry of the caller's.
prepareOver :: IO World -> Addr -> State -> Claimed -> IO Prepared
prepareOver newRegistry suspender state (Claimed between named) = do
    world <- newRegistry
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
    pure (Prepared world deployment live liveCoin (spentRef', spentCoin) (oneEpochAfter live successor) references currentContracts)

-- | The same over a registry deployed from the blueprint the variable names, which the command is then given too.
prepareFrom :: String -> Addr -> State -> Claimed -> IO Prepared
prepareFrom contracts suspender state claim = do
    prepared <- prepareOver (newJointWorldOver contracts 1 1_000) suspender state claim
    pure prepared{preparedBlueprint = contracts}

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

{- | Whether the checkpoint's spend, the fact policy and the change policy refuse the advance the builder makes of the
next rotation of the export over the checkpoint found: what the scripts say of a move the command does not build.
-}
refusingScripts :: Prepared -> [Made] -> IO (Bool, Bool, Bool)
refusingScripts prepared log' = do
    let world = preparedWorld prepared
        deployment = preparedDeployment prepared
        bound = riMaxEquivocators (deployedIdentity (worldDeployed world))
        ref = fst (preparedSpent prepared)
    out <- outputAt world ref
    (move, _) <- either (fail . show) pure (planAdvanceFor bound (stream (base : log')) [madeEvent base] walletAddress (ref, out))
    params <- Evaluation.parameters
    payer <- walletPayer world
    (tx, _) <- built (advanceAttested params deployment (preparedReferences prepared) payer move Keep Map.empty)
    utxo <- chainOutputs <$> readIORef (worldChain world)
    let answers = Evaluation.evaluated params utxo tx
        verdict purpose
            | Evaluation.refusedAt tx answers purpose = pure True
            | Evaluation.acceptedAt tx answers purpose = pure False
            | otherwise = fail "a script was not run"
    policies <- maybe (fail "the deployment has no attestation policies") pure (deploymentPolicies deployment)
    let policy = Evaluation.Minting . PolicyID . artifactScriptHash
    Map.size answers `shouldBe` 3
    (,,)
        <$> verdict (Evaluation.SpendingOf ref)
        <*> verdict (policy (attestationFact policies))
        <*> verdict (policy (attestationChange policies))

-- | A history that holds none of the transactions the chain accepted.
silent :: World -> LedgerProvider NoWitness IO
silent world =
    LedgerProvider
        { acquire = \binding use -> do
            chain <- readIORef (worldChain world)
            session <- sessionOf (runtimeOf noFaults world) chain []
            acquire (providerOver session) binding use
        , submitTx = \_ _ -> fail "a transaction was submitted through the provider"
        }

-- | A history whose provider cannot be read.
unreadable :: World -> LedgerProvider NoWitness IO
unreadable _ =
    LedgerProvider
        { acquire = \_ _ -> pure (Left (AcquisitionReadFailure (BackendReadFailure "connection refused")))
        , submitTx = \_ _ -> fail "a transaction was submitted through the provider"
        }

{- | The command stops over a claimed checkpoint: it says the words given, made of the checkpoint's output, that the
output is where it was, and calls nothing live. What a history reader refused with is quoted as it was given, so the
words of this history's reader are set aside before that is judged.
-}
heldUnderClaim :: (Prepared -> Run) -> [Made] -> (String -> [String]) -> IO ()
heldUnderClaim run log' said = do
    prepared <- prepare UnderClaim claimedFirst
    stoppedUnderClaim prepared (run prepared) log' said

-- | The advance over the claim prepared stops, and what it says does not call the checkpoint live.
stoppedUnderClaim :: Prepared -> Run -> [Made] -> (String -> [String]) -> IO ()
stoppedUnderClaim prepared run log' said = do
    let world = preparedWorld prepared
    sentBefore <- submissionsMade world
    ran <- ranWith advanceCommand run prepared log'
    ranCode ran `shouldNotBe` ExitSuccess
    submissionsMade world `shouldReturn` sentBefore
    mapM_ (ranSaid ran `shouldContain`) (said (renderTxIn (fst (preparedSpent prepared))) <> ["the checkpoint output is where it was"])
    filter ("live" `isInfixOf`) (lines (own (ranSaid ran))) `shouldBe` []
  where
    own = T.unpack . T.replace "no live output holds the token" "" . T.pack

-- | The checkpoint spent by somebody else's transaction, which leaves it with this datum.
movedTo :: RecordedDatum -> Prepared -> IO ()
movedTo datum prepared = do
    let world = preparedWorld prepared
        (ref@(TxIn txId _), _) = preparedSpent prepared
    chain <- readIORef (worldChain world)
    out <- maybe (fail "no checkpoint") pure (Map.lookup ref (chainOutputs chain))
    modifyIORef' (worldChain world) $ \held ->
        held{chainOutputs = Map.insert (TxIn txId (TxIx 99)) (out & datumTxOutL .~ mkInlineDatum (recordedDatumToData datum)) (Map.delete ref (chainOutputs held))}

-- | The run in which this happens once the transaction is built and evaluated, before it is sent.
beforeSending :: IO () -> Run -> Run
beforeSending happens run =
    run
        { runOver = \runtime ->
            let under = runOver run runtime
                transactions = rtTransactions under
             in under{rtTransactions = transactions{trSign = \tx -> happens >> trSign transactions tx}}
        }

{- | What is said once the evaluation refused a built transaction: nothing was submitted, the checkpoint is not said
to be where it was, somebody else may have moved it, and the status shows it.
-}
saysItMayHaveMoved :: Ran -> Expectation
saysItMayHaveMoved ran = do
    ranSaid ran `shouldNotContain` "where it was"
    mapM_
        (ranSaid ran `shouldContain`)
        ["nothing was submitted; nothing was spent", "somebody else may have moved the checkpoint first", "ckeri status"]

-- | The command, its checkpoint spent by somebody else between the read and the send, which leaves this datum.
lostTheRace :: Command -> RecordedDatum -> Prepared -> IO ()
lostTheRace command datum prepared = do
    sentBefore <- submissionsMade (preparedWorld prepared)
    ran <- ranWith command (beforeSending (movedTo datum prepared) plainly) prepared [first']
    ranCode ran `shouldNotBe` ExitSuccess
    submissionsMade (preparedWorld prepared) `shouldReturn` sentBefore
    saysItMayHaveMoved ran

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
the chain the command is given.
-}
data Run = Run
    { runSigner :: Signer
    , runHistory :: World -> LedgerProvider NoWitness IO
    , runOver :: RegistryRuntime -> RegistryRuntime
    }

plainly :: Run
plainly = Run (SignerKeyFile testKeyFile) recorded id

-- | A runtime whose evaluation refuses every script, for want of the checkpoint the command spends.
evaluationRefusing :: Prepared -> RegistryRuntime -> RegistryRuntime
evaluationRefusing prepared runtime =
    runtime
        { rtTransactions =
            transactions
                { trEvaluate = fmap refusing . trEvaluate transactions
                , trForesee = \known -> fmap refusing . trForesee transactions known
                }
        }
  where
    transactions = rtTransactions runtime
    refusing = Map.map (const (Left (UnknownTxIn (fst (preparedSpent prepared)))))

-- | A runtime whose node takes the transaction and whose wait for its confirmation then fails.
confirmationLost :: RegistryRuntime -> RegistryRuntime
confirmationLost runtime =
    runtime{rtTransactions = (rtTransactions runtime){trObserve = \_ -> throwIO (userError "the connection was reset")}}

{- | The same checkpoint with a pool below the premium: the output found holds the floor, the stake and one ada over,
where the registry's premium is two.
-}
drained :: Prepared -> IO Prepared
drained prepared = do
    let world = preparedWorld prepared
        (ref, held) = preparedSpent prepared
        (checkpoint, pool) = termsOf prepared
        left = 1_000_000
        coin = held - pool + left
    left `shouldSatisfy` (< termsPremium checkpoint)
    out <- outputAt world ref
    modifyIORef' (worldChain world) $ \chain ->
        chain{chainOutputs = Map.insert ref (out & coinTxOutL .~ Coin coin) (chainOutputs chain)}
    pure prepared{preparedSpent = (ref, coin), preparedLiveCoin = preparedLiveCoin prepared - pool + left}

ranWith :: Command -> Run -> Prepared -> [Made] -> IO Ran
ranWith command run prepared log' = withSystemTempDirectory "advance-claim" $ \scratch -> do
    blueprint <- getEnv (preparedBlueprint prepared)
    let world = preparedWorld prepared
        work = scratch </> "work"
        exportFile = scratch </> "rotation.cesr"
    createDirectory work
    BS.writeFile exportFile (stream (base : log'))
    asked <- newIORef []
    let script _ use = use (Provided (runOver run (judging asked world)) (runHistory run world)) walletAddress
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
        refusing = plainly{runOver = evaluationRefusing prepared}
    sentBefore <- submissionsMade world
    ran <- ranWith command refusing prepared [first']
    (ranCode ran, ("the local evaluation refused the " <> verb) `isInfixOf` ranSaid ran) `shouldBe` (exitCodeOf ClientRefusal, True)
    filter (`elem` ("\xE000\xE001" :: String)) (ranSaid ran) `shouldBe` ""
    submissionsMade world `shouldReturn` sentBefore

-- | The advance over a suspended checkpoint is refused with the command that lifts it.
suspendedRefused :: String -> Run -> Claimed -> [Made] -> Integer -> IO ()
suspendedRefused contracts run claim log' suspendedOn = do
    prepared <- prepareFrom contracts claimant Suspended claim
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
rotatedOnce prepared = advancedTo prepared [first']

-- | The ordinary facts the advance over the export writes on the checkpoint the fold delivered.
advancedTo :: Prepared -> [Made] -> IO CheckpointDatumV2
advancedTo prepared log' = do
    let world = preparedWorld prepared
        bound = riMaxEquivocators (deployedIdentity (worldDeployed world))
    (move, _) <-
        either (fail . show) pure $
            planAdvanceFor bound (stream (base : log')) [madeEvent base] walletAddress (fst (preparedSpent prepared), outputWith world (preparedLive prepared))
    successorOf move

{- | The advance over the claim is accepted and refutes it: the checkpoint moves to the export's rotation and the
stake is split as a refutation splits it.
-}
refutedByTheAdvance :: String -> Claimed -> [Made] -> Integer -> IO ()
refutedByTheAdvance contracts claim log' reached = do
    prepared <- prepareFrom contracts claimant UnderClaim claim
    (_, moved) <- movedBy advanceCommand prepared log'
    rotated <- advancedTo prepared log'
    let (terms, pool) = termsOf prepared
        premium = termsPremium terms
        stake = claimStake (termsClaim terms)
        treasury = claimRefutedTreasuryAmount (termsClaim terms)
    pool `shouldSatisfy` (>= premium)
    lvSn rotated `shouldBe` reached
    moved
        `shouldBe` Moved
            { movedPayee = (walletAddress, premium + stake - treasury)
            , movedDonation = treasury
            , movedByPayer = 0
            , movedSuccessor = (Just (NoRecordDatum rotated), preparedLiveCoin prepared - premium)
            }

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
        it "is refuted by a sibling at the claimed number, by the ordinary advance" $
            refutedByTheAdvance currentContracts claimedFirst [sibling, afterSibling] 1
        it "is refuted by a rotation numbered past the claimed one, by the ordinary advance" $
            refutedByTheAdvance currentContracts claimedFirst [firstInteraction, pastTheClaim] 2
        it "says an evaluation's refusal in the provider's words, with no mark, and sends nothing" $
            prepare UnderClaim claimedFirst >>= refusedByTheEvaluation advanceCommand "advance"
    describe "a claimed checkpoint of a registry of release 0.15.0, which keeps the earlier rule" $ do
        it "is advanced by the claimed rotation: the claim is refuted" $
            refutedByTheAdvance releasedContracts claimedFirst [first', second'] 1
        it "is refuted by a rotation numbered below the claimed one" $
            refutedByTheAdvance releasedContracts claimedSecond [first', second'] 1
        it "refuses by name a sibling at the claimed number, and builds nothing" $ do
            prepared <- prepareFrom releasedContracts claimant UnderClaim claimedFirst
            refusedUnbuilt
                advanceCommand
                prepared
                [sibling, afterSibling]
                "rotation-is-another: a claim is open for another rotation to sequence number 1, and this registry accepts only that one, or one with a lower number"
            -- the same export is accepted when the claim names the sibling, so what was refused is the event, not the export
            named <- prepareFrom releasedContracts claimant UnderClaim (Claimed [] sibling)
            sentBefore <- submissionsMade (preparedWorld named)
            ran <- ranWith advanceCommand plainly named [sibling, afterSibling]
            ranCode ran `shouldBe` ExitSuccess
            submissionsMade (preparedWorld named) `shouldReturn` (sentBefore + 1)
        it "refuses by name a rotation numbered past the claimed one, and builds nothing" $ do
            prepared <- prepareFrom releasedContracts claimant UnderClaim claimedFirst
            refusedUnbuilt
                advanceCommand
                prepared
                [firstInteraction, pastTheClaim]
                "rotation-past-the-claim: a claim is open for the rotation to sequence number 1, and this registry accepts no rotation past it; yours is to 2"
        it "is not called live when the export's rotation is another than the claimed one" $ do
            prepared <- prepareFrom releasedContracts claimant UnderClaim claimedFirst
            stoppedUnderClaim prepared plainly [sibling, afterSibling] $
                const ["ckeri: registry advance of the claimed checkpoint refused by the command, ", "rotation-is-another: "]
    describe "a claimed checkpoint the advance stops over is not called live" $ do
        it "when the history shows nothing that wrote it" $
            heldUnderClaim (const plainly{runHistory = silent}) [first'] $ \ref ->
                ["writer-evidence-missing: the claimed checkpoint " <> ref <> ": "]
        it "when the history cannot be read" $
            heldUnderClaim (const plainly{runHistory = unreadable}) [first'] $
                const ["ckeri: registry advance of the claimed checkpoint stopped, the provider could not be read: "]
        it "when the export holds no rotation to advance by" $
            heldUnderClaim (const plainly) [] $
                \ref -> ["the claimed checkpoint " <> ref <> ": "]
        it "when the interval from the tip is too short" $
            heldUnderClaim (const plainly{runOver = \runtime -> runtime{rtValidityEnd = pure NoUsableWindow}}) [first'] $ \ref ->
                ["no-validity-window: the interval from the tip is too short to build an advance of the claimed checkpoint " <> ref]
        it "when the evaluation refuses the transaction, after which it does not say where the output is" $ do
            prepared <- prepare UnderClaim claimedFirst
            ran <- ranWith advanceCommand plainly{runOver = evaluationRefusing prepared} prepared [first']
            ranCode ran `shouldNotBe` ExitSuccess
            ranSaid ran `shouldContain` "ckeri: registry advance of the claimed checkpoint stopped, "
            saysItMayHaveMoved ran
            filter ("live" `isInfixOf`) (lines (ranSaid ran)) `shouldBe` []
        it "and a live checkpoint is called live in the words it was" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- ranWith advanceCommand plainly{runOver = \runtime -> runtime{rtValidityEnd = pure NoUsableWindow}} prepared [first']
            ranCode ran `shouldNotBe` ExitSuccess
            mapM_ (ranSaid ran `shouldContain`) ["ckeri: registry advance refused by the command, ", "the live checkpoint output is where it was"]
            filter ("claimed" `isInfixOf`) (lines (ranSaid ran)) `shouldBe` []
        it "and of a live checkpoint it does not say where it is once the evaluation refused the advance" $ do
            prepared <- prepare Unclaimed claimedFirst
            ran <- ranWith advanceCommand plainly{runOver = evaluationRefusing prepared} prepared [first']
            ranCode ran `shouldNotBe` ExitSuccess
            ranSaid ran `shouldContain` "ckeri: registry advance stopped, "
            saysItMayHaveMoved ran
            filter ("claimed" `isInfixOf`) (lines (ranSaid ran)) `shouldBe` []
    describe "a checkpoint somebody else spends before the advance is sent" $ do
        it "names no loss and does not say where it is, after another advance" $ do
            prepared <- prepare Unclaimed claimedFirst
            lostTheRace advanceCommand (NoRecordDatum (preparedNamed prepared)) prepared
        it "says the same of a claimed checkpoint that another refutation spends first" $ do
            prepared <- prepare UnderClaim claimedFirst
            lostTheRace advanceCommand (NoRecordDatum (preparedNamed prepared)) prepared
    describe "what the scripts say of the advances the command does not build, or builds another way" $ do
        -- (the case, how the checkpoint is found, the export, what refuses: the spend, the fact policy, the change policy)
        let cases lower another =
                [ ("a claim of the second rotation, advanced by the first as an ordinary advance", UnderClaim, claimedSecond, [first', second'], lower)
                , ("a claim of the first rotation, advanced by a sibling at its number", UnderClaim, claimedFirst, [sibling, afterSibling], another)
                , ("a claim of the first rotation, advanced by a rotation numbered past it", UnderClaim, claimedFirst, [firstInteraction, pastTheClaim], lower)
                , ("a suspension on the first rotation, advanced by a rotation numbered past it", Suspended, claimedFirst, [firstInteraction, pastTheClaim], (True, False, False))
                , ("a suspension on the second rotation, advanced by the first", Suspended, claimedSecond, [first', second'], (True, False, False))
                , ("a suspension on the first rotation, advanced by a sibling at its number", Suspended, claimedFirst, [sibling, afterSibling], (False, False, True))
                , ("control: a claim of the first rotation, advanced by it", UnderClaim, claimedFirst, [first'], (False, False, False))
                , ("control: a claim of the sibling, advanced by it", UnderClaim, Claimed [] sibling, [sibling], (False, False, False))
                , ("control: a suspension on the first rotation, advanced by it", Suspended, claimedFirst, [first'], (False, False, False))
                , ("control: a suspension on the sibling, advanced by it", Suspended, Claimed [] sibling, [sibling], (False, False, False))
                ]
            generations =
                [ ("over the contracts of these sources", currentContracts, (False, False, False), (False, False, False))
                , ("over the contracts of release 0.15.0", releasedContracts, (True, False, False), (False, False, True))
                ]
        forM_ generations $ \(generation, contracts, lower, another) ->
            describe generation $
                forM_ (cases lower another) $ \(name, state, claim, log', refusing) ->
                    it name $ do
                        prepared <- prepareFrom contracts claimant state claim
                        refusingScripts prepared log' `shouldReturn` refusing
    forM_ [("over the contracts of these sources", currentContracts), ("over the contracts of release 0.15.0", releasedContracts)] $ \(generation, contracts) ->
        describe ("a suspended checkpoint, " <> generation) $ do
            it "is not advanced by the settled rotation: the command names lift" $
                suspendedRefused contracts plainly claimedFirst [first', second'] 1
            it "is not advanced when another valid rotation comes before the settled one" $
                suspendedRefused contracts plainly claimedSecond [first', second'] 2
            it "is not advanced when a sibling at the settled number comes, then a later one" $
                suspendedRefused contracts plainly claimedFirst [sibling, afterSibling] 1
            it "is refused before its history is read" $
                suspendedRefused contracts plainly{runHistory = const noSessionProvider} claimedFirst [first', second'] 1
