{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryProtectedRefutationSpec
Description : the refutation of an open claim on the protected scripts, evaluated by the ledger

A registry that bounds its equivocators (here by one) confirms every advance of a checkpoint by the outgoing receipts of the
witnesses of the roster the checkpoint holds: the change policy of the protected generation reads them from the redeemer, with the
registry's configuration by reference, and refuses a rotation whose receipts are fewer than the bound asks of the roster. Each
transaction here is written by the builder of its move over the deployed protected registry and handed to the ledger's script
evaluator with the registry's published scripts, the checkpoint the previous transaction wrote and the payer's outputs.

The first three examples state the rule of release 0.15.0 and run over its blueprint:

* A claim on the second rotation of an identifier that reuses its keys is refuted by the first rotation, strictly earlier, with
  the receipts of the roster; the same transaction without them, and with fewer than the roster's quorum, is refused by the change
  policy alone.
* A claim on the rotation that follows an interaction event is refuted by a rotation at the interaction's sequence number that a
  colluding quorum receipted: the earlier refutation takes the honest claimant's stake, as the model has it, and the same fork
  advances the checkpoint that holds no claim.
* The matching ordinary advance of a claimed checkpoint, by the claimed rotation itself, is accepted with the roster's receipts and
  refused without them; an advance by an earlier rotation is refused by the checkpoint's own spend, which has the earlier
  refutation for it.
* When the first rotation is not confirmed, it refutes nothing and the claim settles after its window.

Beside them, over the blueprint of these sources, where every accepted rotation refutes a claim: the earlier rotation and
the fork refute it by an ordinary advance, with the same receipts and the same payment, the action of an earlier rotation
is refused by the checkpoint's spend, and an unconfirmed rotation still refutes nothing.
-}
module Cardano.KERI.Deployment.RegistryProtectedRefutationSpec (
    spec,
    Scene (..),
    sceneOver,
    releasedBlueprint,
    currentBlueprint,
    witnesses,
    inceptionOfKey,
    interactionOfKey,
    rotationOfKey,
    over,
    liveOf,
    planted,
    planned,
    advance,
    refuteEarlier,
    answersOf,
    claimTermsOf,
    openedAt,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyStateView (..),
    blake2b_256,
    checkpointDatumToData,
    liveOfInception,
    rotatedLive,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Checkpoint.Suspension (
    RecordedDatum (..),
    RecordedRotation (..),
    SuspensionClaim (..),
    recordedDatumToData,
 )
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData)
import Cardano.KERI.AID.Release (ClaimTerms (..))
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    jointRotationOverWriter,
    parseInceptionExport,
    rotationOverWriter,
 )
import Cardano.KERI.Deployment.KelFixtures qualified as Kel
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), acceptedAt, accepts, refusedAt)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (
    AttestedReferences (..),
    CheckpointMove (..),
    advanceAttested,
    refuteEarlierAttested,
    settleAttested,
    suspendAttested,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Payer (..),
    RegistryDeployment (..),
    activeTokenName,
    checkpointAddress,
 )
import Cardano.KERI.Deployment.RegistryBookingChain qualified as Chain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), walletAddress)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built, txIn)
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), ScriptArtifact (..))
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL, treasuryDonationTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Inject (..), Network (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Either (isLeft)
import Data.Foldable (toList)
import Data.IORef (readIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Test.Hspec (Spec, describe, it, shouldBe)

-- | The deployed protected registry, its published scripts, the ledger's parameters and the payer of every transaction.
data Scene = Scene
    { sceneDeployment :: !RegistryDeployment
    , sceneReferences :: !AttestedReferences
    , sceneParameters :: !(PParams ConwayEra)
    , scenePayer :: !Payer
    , sceneChain :: !(Map.Map TxIn (TxOut ConwayEra))
    , sceneChange :: !PolicyID
    , sceneFact :: !PolicyID
    , sceneRegistry :: !Chain.World
    }

-- | The environment variable of the blueprint of release 0.15.0.
releasedBlueprint :: String
releasedBlueprint = "KERI_RELEASED_BLUEPRINT"

-- | The environment variable of the blueprint of these sources.
currentBlueprint :: String
currentBlueprint = "KERI_ATTESTED_BLUEPRINT"

-- | A registry with a fault bound of one, deployed from the blueprint the environment variable names.
sceneOver :: String -> IO Scene
sceneOver variable = do
    joint <- Chain.newJointWorldOver variable 1 1_000
    let deployed = Chain.worldDeployed joint
        record = deployedRecord deployed
    deployment <-
        either
            (fail . show)
            pure
            (deriveRecordedDeployment (Chain.worldBlueprint joint) (deployedIdentity deployed) record)
    policies <- maybe (fail "the registry has no attestation policies") pure (deploymentPolicies deployment)
    ledger <- readIORef (Chain.worldChain joint)
    let outputs = chainOutputs ledger
        resolve label reference =
            let ref = txInOfReference reference
             in maybe (fail (label <> ": the record names an output the chain does not hold")) (pure . (,) ref) (Map.lookup ref outputs)
        resolveOptional label = maybe (fail ("the record names no " <> label)) (resolve label)
    checkpoint <- resolve "checkpoint validator" (scriptOutput (recordCheckpoint record))
    fact <- resolveOptional "fact policy" (scriptOutput <$> recordFactPolicy record)
    change <- resolveOptional "change policy" (scriptOutput <$> recordChangePolicy record)
    claim <- resolveOptional "claim policy" (scriptOutput <$> recordClaimPolicy record)
    configuration <- resolve "configuration" (recordConfiguration record)
    parameters <- Evaluation.parameters
    let payer =
            Payer
                { payerAddress = walletAddress
                , payerRules = singularFundingRules
                , payerFunds = [(txIn (0x31 + k), mkBasicTxOut walletAddress (inject (Coin (size * 1_000_000)))) | (k, size) <- [(0, 5_000), (1, 4_000), (2, 3_000)]]
                }
    pure
        Scene
            { sceneDeployment = deployment
            , sceneReferences =
                AttestedReferences
                    { attestedCheckpointScript = checkpoint
                    , attestedFactScript = fact
                    , attestedChangeScript = change
                    , attestedConfiguration = Just configuration
                    , attestedClaimScript = Just claim
                    }
            , sceneParameters = parameters
            , scenePayer = payer
            , sceneChain = Map.union outputs (Map.fromList (payerFunds payer))
            , sceneChange = PolicyID (artifactScriptHash (attestationChange policies))
            , sceneFact = PolicyID (artifactScriptHash (attestationFact policies))
            , sceneRegistry = joint
            }

-- ---------------------------------------------------------------------------
-- Identifiers and the events they write
-- ---------------------------------------------------------------------------

-- | The five witnesses every identifier opens with.
witnesses :: [Word8]
witnesses = [20 .. 24]

-- | An identifier whose one key never changes: each rotation reveals it and commits to it again.
inceptionOfKey :: Word8 -> Kel.Made
inceptionOfKey key = Kel.inception (Kel.Inception [key] (Kel.Count 1) [key] (Kel.Count 1) witnesses 3 [])

-- | A rotation after an event: the witnesses it cuts and adds, and the witnesses of the rotated roster that receipt it.
rotationOfKey :: Word8 -> Kel.Made -> Int -> [Word8] -> [Word8] -> [Word8] -> Kel.Made
rotationOfKey key prior sn cuts adds receipted =
    Kel.rotation
        Kel.Rotation
            { Kel.rotAid = Kel.madeAid prior
            , Kel.rotSn = sn
            , Kel.rotPrior = Kel.madeDigest prior
            , Kel.rotPriorNext = Kel.madeNext prior
            , Kel.rotKeys = [key]
            , Kel.rotThreshold = Kel.Count 1
            , Kel.rotNext = [key]
            , Kel.rotNextThreshold = Kel.Count 1
            , Kel.rotCuts = cuts
            , Kel.rotAdds = adds
            , Kel.rotToad = 3
            , Kel.rotSigners = [key]
            , Kel.rotWitnesses = receipted
            }

-- | An interaction event: it changes no key and no witness.
interactionOfKey :: Word8 -> Kel.Made -> Int -> Kel.Made
interactionOfKey key prior sn =
    Kel.interaction
        Kel.Interaction
            { Kel.ixnAid = Kel.madeAid prior
            , Kel.ixnSn = sn
            , Kel.ixnPrior = Kel.madeDigest prior
            , Kel.ixnNext = Kel.madeNext prior
            , Kel.ixnKeys = [key]
            , Kel.ixnSigners = [key]
            }

-- | The rotation of an event over the key state the events before it left.
over :: KeyStateView -> [ByteString] -> Kel.Made -> IO RotationExport
over live writer event = either (fail . show) pure (rotationOverWriter live writer (Kel.madeMessage event))

-- ---------------------------------------------------------------------------
-- The checkpoint and the moves written over it
-- ---------------------------------------------------------------------------

-- | The terms of the registry's checkpoints and of a claim on one.
checkpointTermsOf :: Scene -> CheckpointTerms
checkpointTermsOf = registryCheckpointTerms . deploymentTerms . sceneDeployment

claimTermsOf :: Scene -> ClaimTerms
claimTermsOf = termsClaim . checkpointTermsOf

-- | The slot the claim's transaction ends at and the instant it stands for in milliseconds.
claimSlots :: (SlotNo, SlotNo)
claimSlots = (SlotNo 1_000, SlotNo 1_100)

openedAt :: Integer
openedAt = (1_700_000_000 + 100) * 1_000

-- | The first slot a claim's window has passed from.
windowPassedFrom :: Scene -> SlotNo
windowPassedFrom s = SlotNo (fromInteger (1_100 + claimWindowMilliseconds (claimTermsOf s) `div` 1_000 + 1))

-- | The checkpoint with nothing recorded of an identifier: its token, its live datum and a pool of three million lovelace beyond its floor.
planted :: Scene -> CheckpointDatumV2 -> TxIn -> (TxIn, TxOut ConwayEra)
planted s live ref =
    ( ref
    , mkBasicTxOut
        (checkpointAddress deployment)
        (MaryValue (Coin (floor' + 3_000_000)) (MultiAsset (Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) 1))))
        & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 live))
    )
  where
    deployment = sceneDeployment s
    terms = checkpointTermsOf s
    floor' = registryMinimumAda (deploymentTerms deployment) + termsDeposit terms + termsFreezeBond terms
    registry = Chain.registryOf (sceneRegistry s)
    policy = PolicyID (ScriptHash (fromJust (hashFromBytes (registryStatePolicy registry))))
    name = activeTokenName registry (lvAid live)

-- | The live datum a registration of the inception leaves.
liveOf :: InceptionExport -> CheckpointDatumV2
liveOf opening = liveOfInception (BS.replicate 29 0x11) 0 (inceptionDatum opening) (inceptionQualified opening)

-- | The output a transaction wrote at an index.
outputOf :: ConwayTx -> Integer -> TxIn
outputOf tx index = TxIn (txIdTx tx) (TxIx (fromInteger index))

-- | The ledger's answer for each purpose of a transaction, over the registry's outputs and what the transactions before wrote.
answersOf :: Scene -> Map.Map TxIn (TxOut ConwayEra) -> ConwayTx -> Evaluation.Answers
answersOf s extra = Evaluation.evaluated (sceneParameters s) (Map.union extra (sceneChain s))

-- | Whether the change policy alone refuses the transaction: the checkpoint's spend and the fact policy accept it.
refusedByChangePolicyAlone :: Scene -> ConwayTx -> Evaluation.Answers -> TxIn -> Bool
refusedByChangePolicyAlone s tx answers spent =
    refusedAt tx answers (Minting (sceneChange s))
        && all (acceptedAt tx answers) [SpendingOf spent, Minting (sceneFact s)]

-- | Whether the checkpoint's own spend refuses the transaction.
refusedBySpend :: Evaluation.Answers -> ConwayTx -> TxIn -> Bool
refusedBySpend answers tx spent = refusedAt tx answers (SpendingOf spent)

payee :: Addr
payee = Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x20))))) StakeRefNull

-- | A claim of a rotation on a checkpoint, written by the builder: the transaction and the record the claim holds.
openClaim :: Scene -> (TxIn, TxOut ConwayEra) -> CheckpointDatumV2 -> RotationExport -> IO (ConwayTx, SuspensionClaim)
openClaim s spent facts rx = do
    rotatedFacts <- maybe (fail "the rotation cannot be applied to the checkpoint") pure (rotatedLive facts (rotationDatum rx))
    let evidence = (rotationEvidence rx){aeCtrlSigs = rotationEventSignatures rx}
        claim =
            SuspensionClaim
                { scSuspender = serialiseAddr (payerAddress (scenePayer s))
                , scSn = lvSn rotatedFacts
                , scDigest = blake2b_256 (aeEventBytes evidence)
                , scOpenedAt = openedAt
                , scStake = claimStake (claimTermsOf s)
                }
        move =
            CheckpointMove
                { moveSpent = spent
                , moveSuccessor = recordedDatumToData (CheckpointClaimedDatum facts claim)
                , movePayload = advanceEvidenceData evidence
                , movePayee = payerAddress (scenePayer s)
                , moveOutgoingReceipts = []
                }
    (tx, _) <- built (suspendAttested (sceneParameters s) (sceneDeployment s) (sceneReferences s) (scenePayer s) move (asPlcData (V2 rotatedFacts)) claimSlots Map.empty)
    pure (tx, claim)

-- | The checkpoint the claim's transaction wrote, which holds the claim.
claimedOutput :: ConwayTx -> IO (TxIn, TxOut ConwayEra)
claimedOutput tx = case toList (tx ^. bodyTxL . outputsTxBodyL) of
    out : _ -> pure (outputOf tx 0, out)
    [] -> fail "the claim wrote no checkpoint"

-- | The earlier refutation, and the advance, of a move.
refuteEarlier, advance :: Scene -> CheckpointMove -> IO ConwayTx
refuteEarlier s move = fst <$> built (refuteEarlierAttested (sceneParameters s) (sceneDeployment s) (sceneReferences s) (scenePayer s) move Keep Map.empty)
advance s move = fst <$> built (advanceAttested (sceneParameters s) (sceneDeployment s) (sceneReferences s) (scenePayer s) move Keep Map.empty)

-- | The move a stream plans over a claimed checkpoint, with the receipts of the roster the joint reader finds in it.
planned :: Scene -> ByteString -> [ByteString] -> (TxIn, TxOut ConwayEra) -> IO CheckpointMove
planned _ stream writer spent = either (fail . show) (pure . fst) (planAdvanceFor (Just 1) stream writer payee spent)

-- | What the earlier refutation of a claim pays: the treasury amount is donated and the payee takes the rest of the stake and the premium.
paysTheStake :: Scene -> SuspensionClaim -> ConwayTx -> Bool
paysTheStake s claim tx = donated == treasury && paid == [premium + scStake claim - treasury]
  where
    treasury = claimRefutedTreasuryAmount (claimTermsOf s)
    premium = termsPremium (checkpointTermsOf s)
    Coin donated = tx ^. bodyTxL . treasuryDonationTxBodyL
    paid = [c | out <- drop 1 (toList (tx ^. bodyTxL . outputsTxBodyL)), out ^. addrTxOutL == payee, let Coin c = out ^. coinTxOutL]

spec :: Spec
spec = releasedRuleSpec >> currentRuleSpec

-- | The rule of release 0.15.0: the claimed rotation, or one strictly earlier under an action of its own.
releasedRuleSpec :: Spec
releasedRuleSpec = describe "the refutation of an open claim, on the protected scripts of release 0.15.0, evaluated by the ledger" $ do
    it "refutes a claim on a rotation of reused keys by the first rotation with a quorum of the roster's receipts, and refuses the same without them" $ do
        s <- sceneOver releasedBlueprint
        let key = 5
            icp = inceptionOfKey key
            r1 = rotationOfKey key icp 1 [] [] witnesses
            r2 = rotationOfKey key r1 2 [] [] witnesses
            stream = Kel.stream [icp, r1, r2]
        opening <- either fail pure (parseInceptionExport stream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            tip = planted s facts (txIn 0xd1)
        rx2 <- over (inceptionDatum opening) [icpBytes] r2
        (claimTx, claim) <- openClaim s tip facts rx2
        accepts (answersOf s (Map.fromList [tip]) claimTx) `shouldBe` True
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        move <- planned s stream [icpBytes] claimedOut
        -- the planner keeps the least the registry asks of the five witnesses under a fault bound of one
        length (moveOutgoingReceipts move) `shouldBe` 4
        -- the earlier rotation with those receipts: every purpose accepts, the stake is paid out
        confirmed <- refuteEarlier s move
        accepts (answersOf s known confirmed) `shouldBe` True
        paysTheStake s claim confirmed `shouldBe` True
        -- the same transaction without the receipts, and with one fewer than that quorum: the change policy alone refuses
        forM_ [[], take 3 (moveOutgoingReceipts move)] $ \receipts -> do
            tx <- refuteEarlier s move{moveOutgoingReceipts = receipts}
            let answers = answersOf s known tx
            accepts answers `shouldBe` False
            refusedByChangePolicyAlone s tx answers (fst claimedOut) `shouldBe` True
    it "refutes an honest claim by a fork at a lower sequence number that a colluding quorum receipted, as the model has it" $ do
        s <- sceneOver releasedBlueprint
        let key = 6
            icp = inceptionOfKey key
            interaction' = interactionOfKey key icp 1
            honest = rotationOfKey key interaction' 2 [] [] witnesses
            fork = rotationOfKey key icp 1 [] [] witnesses
            honestStream = Kel.stream [icp, interaction', honest]
            forkStream = Kel.stream [icp, fork]
        opening <- either fail pure (parseInceptionExport honestStream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            tip = planted s facts (txIn 0xd2)
        rxHonest <- over (inceptionDatum opening) [icpBytes] honest
        (claimTx, claim) <- openClaim s tip facts rxHonest
        accepts (answersOf s (Map.fromList [tip]) claimTx) `shouldBe` True
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        -- the fork advances the checkpoint that holds no claim, today
        forkOnTip <- planned s forkStream [icpBytes] tip
        ordinary <- advance s forkOnTip
        accepts (answersOf s (Map.fromList [tip]) ordinary) `shouldBe` True
        -- under the claim, the fork is a refutation by an earlier rotation and takes the claimant's stake
        forkMove <- planned s forkStream [icpBytes] claimedOut
        refuting <- refuteEarlier s forkMove
        accepts (answersOf s known refuting) `shouldBe` True
        paysTheStake s claim refuting `shouldBe` True
        -- not by the arm that refutes by the claimed rotation itself: the checkpoint's spend refuses it
        asAdvance <- advance s forkMove
        refusedBySpend (answersOf s known asAdvance) asAdvance (fst claimedOut) `shouldBe` True
        -- without the receipts of the roster the fork refutes nothing
        bare <- refuteEarlier s forkMove{moveOutgoingReceipts = []}
        refusedByChangePolicyAlone s bare (answersOf s known bare) (fst claimedOut) `shouldBe` True
        -- the matching ordinary advance: the claimed rotation itself, receipted by the roster, is accepted; without receipts, refused by the change policy alone
        let honestOnly = Kel.stream [icp, honest]
        matching <- planned s honestOnly [icpBytes] claimedOut
        refutedByOwn <- advance s matching
        accepts (answersOf s known refutedByOwn) `shouldBe` True
        paysTheStake s claim refutedByOwn `shouldBe` True
        unreceipted <- advance s matching{moveOutgoingReceipts = []}
        refusedByChangePolicyAlone s unreceipted (answersOf s known unreceipted) (fst claimedOut) `shouldBe` True
        -- the claimed rotation is no earlier rotation than itself: the earlier arm refuses it at the spend
        atClaim <- refuteEarlier s matching
        refusedBySpend (answersOf s known atClaim) atClaim (fst claimedOut) `shouldBe` True
    it "lets a claim settle when the first rotation is unconfirmed: it refutes nothing at any time and the window passes" $ do
        s <- sceneOver releasedBlueprint
        let key = 7
            icp = inceptionOfKey key
            r1 = rotationOfKey key icp 1 [] [] [20, 21, 22]
            r2 = rotationOfKey key r1 2 [] [] witnesses
            stream = Kel.stream [icp, r1, r2]
        opening <- either fail pure (parseInceptionExport stream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            view0 = inceptionDatum opening
            tip = planted s facts (txIn 0xd3)
        isLeft (jointRotationOverWriter 1 view0 [icpBytes] stream) `shouldBe` True
        rx2 <- over view0 [icpBytes] r2
        (claimTx, claim) <- openClaim s tip facts rx2
        accepts (answersOf s (Map.fromList [tip]) claimTx) `shouldBe` True
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        -- the first rotation, offered without a quorum of the roster, refutes nothing
        unconfirmed <- either (fail . show) (pure . fst) (planAdvanceFor Nothing stream [icpBytes] payee claimedOut)
        offered <- refuteEarlier s unconfirmed{moveOutgoingReceipts = []}
        refusedByChangePolicyAlone s offered (answersOf s known offered) (fst claimedOut) `shouldBe` True
        -- the settlement before the window has passed is refused by the checkpoint, and after it accepted, paying the claimant the bond and the stake
        let suspendedDatum = recordedDatumToData (CheckpointSuspendedDatum facts (RecordedRotation (scSn claim) (scDigest claim)))
            settleMove =
                CheckpointMove
                    { moveSpent = claimedOut
                    , moveSuccessor = suspendedDatum
                    , movePayload = PLC.List []
                    , movePayee = payerAddress (scenePayer s)
                    , moveOutgoingReceipts = []
                    }
            settleFrom from = fst <$> built (settleAttested (sceneParameters s) (sceneDeployment s) (sceneReferences s) (scenePayer s) settleMove from Nothing Map.empty)
        early <- settleFrom (SlotNo (let SlotNo from = windowPassedFrom s in from - 3))
        refusedBySpend (answersOf s known early) early (fst claimedOut) `shouldBe` True
        settled <- settleFrom (windowPassedFrom s)
        accepts (answersOf s known settled) `shouldBe` True

-- | The rule of these sources: every rotation the checkpoint would accept without the claim refutes it.
currentRuleSpec :: Spec
currentRuleSpec = describe "the refutation of an open claim, on the protected scripts of these sources, evaluated by the ledger" $ do
    it "refutes a claim on a rotation of reused keys by an advance to the first rotation with a quorum of the roster's receipts, and refuses the same without them" $ do
        s <- sceneOver currentBlueprint
        let key = 5
            icp = inceptionOfKey key
            r1 = rotationOfKey key icp 1 [] [] witnesses
            r2 = rotationOfKey key r1 2 [] [] witnesses
            stream = Kel.stream [icp, r1, r2]
        opening <- either fail pure (parseInceptionExport stream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            tip = planted s facts (txIn 0xd1)
        rx2 <- over (inceptionDatum opening) [icpBytes] r2
        (claimTx, claim) <- openClaim s tip facts rx2
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        move <- planned s stream [icpBytes] claimedOut
        confirmed <- advance s move
        accepts (answersOf s known confirmed) `shouldBe` True
        paysTheStake s claim confirmed `shouldBe` True
        forM_ [[], take 3 (moveOutgoingReceipts move)] $ \receipts -> do
            tx <- advance s move{moveOutgoingReceipts = receipts}
            let answers = answersOf s known tx
            accepts answers `shouldBe` False
            refusedByChangePolicyAlone s tx answers (fst claimedOut) `shouldBe` True
        byAction <- refuteEarlier s move
        refusedBySpend (answersOf s known byAction) byAction (fst claimedOut) `shouldBe` True
    it "refutes an honest claim by a fork at a lower sequence number that a colluding quorum receipted, as the model has it" $ do
        s <- sceneOver currentBlueprint
        let key = 6
            icp = inceptionOfKey key
            interaction' = interactionOfKey key icp 1
            honest = rotationOfKey key interaction' 2 [] [] witnesses
            fork = rotationOfKey key icp 1 [] [] witnesses
            honestStream = Kel.stream [icp, interaction', honest]
            forkStream = Kel.stream [icp, fork]
        opening <- either fail pure (parseInceptionExport honestStream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            tip = planted s facts (txIn 0xd2)
        rxHonest <- over (inceptionDatum opening) [icpBytes] honest
        (claimTx, claim) <- openClaim s tip facts rxHonest
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        forkMove <- planned s forkStream [icpBytes] claimedOut
        refuting <- advance s forkMove
        accepts (answersOf s known refuting) `shouldBe` True
        paysTheStake s claim refuting `shouldBe` True
        bare <- advance s forkMove{moveOutgoingReceipts = []}
        refusedByChangePolicyAlone s bare (answersOf s known bare) (fst claimedOut) `shouldBe` True
        byAction <- refuteEarlier s forkMove
        refusedBySpend (answersOf s known byAction) byAction (fst claimedOut) `shouldBe` True
    it "lets a claim settle when the first rotation is unconfirmed: an advance to it refutes nothing" $ do
        s <- sceneOver currentBlueprint
        let key = 7
            icp = inceptionOfKey key
            r1 = rotationOfKey key icp 1 [] [] [20, 21, 22]
            r2 = rotationOfKey key r1 2 [] [] witnesses
            stream = Kel.stream [icp, r1, r2]
        opening <- either fail pure (parseInceptionExport stream)
        let facts = liveOf opening
            icpBytes = reEventBytes (inceptionEvidence opening)
            tip = planted s facts (txIn 0xd3)
        rx2 <- over (inceptionDatum opening) [icpBytes] r2
        (claimTx, claim) <- openClaim s tip facts rx2
        claimedOut <- claimedOutput claimTx
        let known = Map.fromList [tip, claimedOut]
        unconfirmed <- either (fail . show) (pure . fst) (planAdvanceFor Nothing stream [icpBytes] payee claimedOut)
        offered <- advance s unconfirmed{moveOutgoingReceipts = []}
        refusedByChangePolicyAlone s offered (answersOf s known offered) (fst claimedOut) `shouldBe` True
        let settleMove =
                CheckpointMove
                    { moveSpent = claimedOut
                    , moveSuccessor = recordedDatumToData (CheckpointSuspendedDatum facts (RecordedRotation (scSn claim) (scDigest claim)))
                    , movePayload = PLC.List []
                    , movePayee = payerAddress (scenePayer s)
                    , moveOutgoingReceipts = []
                    }
        settled <- fst <$> built (settleAttested (sceneParameters s) (sceneDeployment s) (sceneReferences s) (scenePayer s) settleMove (windowPassedFrom s) Nothing Map.empty)
        accepts (answersOf s known settled) `shouldBe` True
