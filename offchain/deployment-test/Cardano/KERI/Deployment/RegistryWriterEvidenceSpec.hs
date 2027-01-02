{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryWriterEvidenceSpec
Description : the signed bytes that wrote a checkpoint are resolved from the chain, bound to the output and the claim they wrote

The provider is Singular's own interface ('Session') over the history of the active token, read by the code the
readback uses. The rotation of an advance is the evidence of the one claim of its change attestation that is an
Advance of the checkpoint validator, names the output spent and continues at the output the walk reached; evidence
that did not fit inline is the opening of the hash proof the transaction spends, found through the history of the
proof's own token and bound to its name.
-}
module Cardano.KERI.Deployment.RegistryWriterEvidenceSpec (spec) where

import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.AdvanceAttestation (advanceEnvelopeData, changeIssueData)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), checkpointDatumFromData)
import Cardano.KERI.AID.Checkpoint.Registration (proofTokenName)
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, hashProofMintData)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Advance (WriterMissing (..), renderWriterMissing)
import Cardano.KERI.Deployment.Registry.Readback (writerOf)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), deploymentScripts, outputReferenceOf, payerAddress)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (Scenario (..))
import Cardano.KERI.Deployment.RegistryReadbackSpec (
    Form (..),
    Move,
    World (..),
    advanceTo,
    archiveKey,
    attestedOf,
    historical,
    movedTx,
    providerOf,
    refutesEarlierBy,
    releasedOf,
    resolvesBy,
    settles,
    shownBy,
    suspends,
    worldOf,
 )
import Cardano.KERI.Deployment.RegistryTestSupport (quoted)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (outputAt, walletOf)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..))
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), ExUnits (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..))
import Cardano.Ledger.Api.Tx (bodyTxL, mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mintTxBodyL, mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, mkBasicTxOut)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM_)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text qualified as T
import KERI.CESR (aidDigest)
import Lens.Micro ((%~), (&), (.~))
import PlutusCore.Data qualified as PLC
import Singular.Registry.LedgerProvider (HistoricalTransaction (..), HistoryFailure (..), ReadFailure (..))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

identifier :: ByteString
identifier = "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"

changePolicyOf :: RegistryDeployment -> PolicyID
changePolicyOf deployment = case deploymentPolicies deployment of
    Just policies -> PolicyID (artifactScriptHash (attestationChange policies))
    Nothing -> error "an attested deployment"

-- | A claim of a change attestation: the action, the checkpoint policy, the output spent, the evidence, the output continued at.
data Claim = Claim Integer ByteString TxIn ByteString Integer

-- | The advance that spends a checkpoint output under the claims given: its change attestation carries them as its Issue.
advanceWith :: RegistryDeployment -> [Claim] -> (TxIn, TxOut ConwayEra) -> ConwayTx
advanceWith deployment claims spent@(_, out) = attesting deployment claims (movedTx (liveOf out) (advanceTo Attested 1) spent)

-- | The transaction under the change attestation that carries the claims given as its Issue.
attesting :: RegistryDeployment -> [Claim] -> ConwayTx -> ConwayTx
attesting deployment claims tx =
    tx
        & bodyTxL . mintTxBodyL .~ MultiAsset (Map.singleton (changePolicyOf deployment) (Map.singleton (AssetName "claim") 1))
        & witsTxL . rdmrsTxWitsL %~ (\(Redeemers m) -> Redeemers (Map.insert (ConwayMinting (AsIx 0)) (Data issue, ExUnits 0 0) m))
  where
    issue = changeIssueData [(envelope action policy ref bytes, index) | Claim action policy ref bytes index <- claims]
    envelope action policy ref bytes =
        let OutputReference txid ix = outputReferenceOf ref
         in advanceEnvelopeData action policy (txid, ix) (advanceEvidenceData (AdvanceEvidence bytes [] [] [] []))

liveOf :: TxOut ConwayEra -> CheckpointDatumV2
liveOf out = case inlineDatumOf out >>= checkpointDatumFromData of
    Just (V2 live@CheckpointLive{}) -> live
    _ -> error "a live datum"

checkpointPolicyOf :: RegistryDeployment -> ByteString
checkpointPolicyOf = scriptHashBytes . artifactScriptHash . scriptsCheckpoint . deploymentScripts

-- | The writer of the output an advance made, over the history of the fold and the advance.
writerAfter :: World -> RegistryDeployment -> [Claim] -> IO (Either WriterMissing [ByteString])
writerAfter w deployment claims = do
    let advance = advanceWith deployment claims (wHolding w)
        latest = outputAt advance 0
    writerOf deployment (providerOf [latest] (shownBy w [wFold w, historical advance [wHolding w]] [wBooking w, wFold w])) identifier (fst latest)

-- | One move of the history of a checkpoint: it keeps the key state, or installs the rotation whose bytes its change attestation carries.
data Step = Keeps Move | Installs Move [ByteString]

-- | The transactions of the moves made of the checkpoint the fold delivered, one after the other, and the output they leave.
historyOf :: RegistryDeployment -> World -> [Step] -> ([HistoricalTransaction], (TxIn, TxOut ConwayEra))
historyOf deployment w = foldl' step ([], wHolding w)
  where
    base = liveOf (snd (wHolding w))
    step (shown, spent@(ref, _)) = \case
        Keeps move -> let tx = movedTx base move spent in (shown <> [historical tx [spent]], outputAt tx 0)
        Installs move bytes ->
            let tx = attesting deployment [Claim 1 (checkpointPolicyOf deployment) ref b 0 | b <- bytes] (movedTx base move spent)
             in (shown <> [historical tx [spent]], outputAt tx 0)

-- | The writer of the checkpoint the moves leave.
writerThrough :: World -> RegistryDeployment -> [Step] -> IO (Either WriterMissing [ByteString])
writerThrough w deployment steps = do
    let (shown, latest) = historyOf deployment w steps
    writerOf deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) identifier (fst latest)

absent :: Either WriterMissing a -> Bool
absent = \case
    Left (WriterEvidenceAbsent _) -> True
    _ -> False

-- | The walk could not go on: it says that the history cannot be followed, not that bytes it never looked for are absent.
unfollowed :: Either WriterMissing a -> Bool
unfollowed = either (("the history from the registration to the live checkpoint cannot be followed: " `isPrefixOf`) . renderWriterMissing) (const False)

spec :: Spec
spec = describe "the signed bytes that wrote a checkpoint, from the chain, bound to the output and the claim" $ do
    describe "the rotation of an advance" $ do
        it "is the evidence of the claim that is an Advance of the checkpoint validator, names the output spent and continues at the output reached" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            let claim = Claim 1 (checkpointPolicyOf deployment) (fst (wHolding w)) "the rotation bytes" 0
            written <- writerAfter w deployment [claim]
            fmap (drop 1) written `shouldBe` Right ["the rotation bytes"]
            fmap length written `shouldBe` Right 2
        it "ignores the claims of other outputs and takes the one that is its own" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            let own = Claim 1 (checkpointPolicyOf deployment) (fst (wHolding w)) "own" 0
                other = Claim 1 (checkpointPolicyOf deployment) (TxIn (historicalId (wFold w)) (TxIx 9)) "other" 1
            fmap (drop 1) <$> writerAfter w deployment [other, own] `shouldReturn` Right ["own"]
        it "refuses a claim that names another output than the one spent" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            writerAfter w deployment [Claim 1 (checkpointPolicyOf deployment) (TxIn (historicalId (wFold w)) (TxIx 9)) "x" 0] >>= (`shouldSatisfy` absent)
        it "refuses a claim that continues at another output than the checkpoint's" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            writerAfter w deployment [Claim 1 (checkpointPolicyOf deployment) (fst (wHolding w)) "x" 1] >>= (`shouldSatisfy` absent)
        it "refuses a claim of another action than an Advance, and a claim of another checkpoint policy" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            writerAfter w deployment [Claim 2 (checkpointPolicyOf deployment) (fst (wHolding w)) "x" 0] >>= (`shouldSatisfy` absent)
            writerAfter w deployment [Claim 1 (BS.replicate 28 7) (fst (wHolding w)) "x" 0] >>= (`shouldSatisfy` absent)
        it "refuses contradictory claims for the output, and accepts the same claim twice" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            let claim bytes = Claim 1 (checkpointPolicyOf deployment) (fst (wHolding w)) bytes 0
            writerAfter w deployment [claim "one", claim "two"] >>= (`shouldSatisfy` unfollowed)
            fmap (drop 1) <$> writerAfter w deployment [claim "one", claim "one"] `shouldReturn` Right ["one"]
        it "refuses an advance of a deployment that has no change attestation" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            let bare = deployment{deploymentPolicies = Nothing}
                advance = advanceWith deployment [Claim 1 (checkpointPolicyOf deployment) (fst (wHolding w)) "x" 0] (wHolding w)
                latest = outputAt advance 0
            writerOf bare (providerOf [latest] (shownBy w [wFold w, historical advance [wHolding w]] [wBooking w, wFold w])) identifier (fst latest)
                >>= (`shouldSatisfy` unfollowed)
    describe "the installed writer through a claim" $ do
        let throughUnder deploymentOf steps = do
                w <- worldOf "reference:I02"
                deployment <- deploymentOf w
                writerThrough w deployment steps
            through = throughUnder attestedOf
            -- the action of an earlier rotation is on the chain of release 0.15.0 only
            throughReleased = throughUnder releasedOf
            installed = fmap (drop 1)
        it "walks through the opening of a claim and its settlement, and the lift that installs the settled rotation" $ do
            through [Keeps suspends, Keeps settles, Installs (resolvesBy 2) ["R2"]] >>= (`shouldBe` Right ["R2"]) . installed
        it "walks through the opening of a claim and its refutation by the claimed rotation itself" $
            through [Keeps suspends, Installs (resolvesBy 2) ["R2"]] >>= (`shouldBe` Right ["R2"]) . installed
        it "installs the earlier rotation that refutes a claim, and never the claimed one: the history holds the inception and R1 once" $ do
            written <- throughReleased [Keeps suspends, Installs (refutesEarlierBy 1) ["R1"]]
            installed written `shouldBe` Right ["R1"]
            fmap length written `shouldBe` Right 2
            fmap (elem "R2") written `shouldBe` Right False
        it "walks on through every move: the next ordinary advance after a settlement, a claim refutation and an earlier refutation succeeds" $ do
            through [Keeps suspends, Keeps settles, Installs (resolvesBy 2) ["R2"], Installs (resolvesBy 1) ["R3"]] >>= (`shouldBe` Right ["R2", "R3"]) . installed
            through [Keeps suspends, Installs (resolvesBy 2) ["R2"], Installs (resolvesBy 1) ["R3"]] >>= (`shouldBe` Right ["R2", "R3"]) . installed
            throughReleased [Keeps suspends, Installs (refutesEarlierBy 1) ["R1"], Installs (resolvesBy 1) ["R2"]] >>= (`shouldBe` Right ["R1", "R2"]) . installed
        it "refuses an earlier refutation whose change attestation is absent or contradicts itself" $ do
            throughReleased [Keeps suspends, Keeps (refutesEarlierBy 1)] >>= (`shouldSatisfy` absent)
            throughReleased [Keeps suspends, Installs (refutesEarlierBy 1) ["R1", "R1 but another"]] >>= (`shouldSatisfy` unfollowed)
            throughReleased [Keeps suspends, Installs (refutesEarlierBy 1) ["R1", "R1"]] >>= (`shouldBe` Right ["R1"]) . installed
        it "by the rule of these sources, installs a rotation below the claimed one that refutes by an ordinary advance, which the rule of release 0.15.0 cannot follow" $ do
            written <- through [Keeps suspends, Installs (resolvesBy 1) ["R1"]]
            installed written `shouldBe` Right ["R1"]
            fmap length written `shouldBe` Right 2
            fmap (elem "R2") written `shouldBe` Right False
            throughReleased [Keeps suspends, Installs (resolvesBy 1) ["R1"]] >>= (`shouldSatisfy` unfollowed)
        it "by the rule of these sources, cannot follow a history that holds the action of an earlier rotation" $
            through [Keeps suspends, Installs (refutesEarlierBy 1) ["R1"]] >>= (`shouldSatisfy` unfollowed)
    describe "the fold" $
        it "must create the checkpoint output the walk reached, not another output of its own" $ do
            w <- worldOf "reference:I02"
            written <- writerOf (scRegistry (wScenario w)) (providerOf [wHolding w] (shownBy w [wFold w] [wBooking w, wFold w])) identifier (TxIn (historicalId (wFold w)) (TxIx 9))
            written `shouldSatisfy` unfollowed
    describe "evidence that did not fit inline: explicit reliance on the hash proof the transaction spends" $ do
        let proofPolicy deployment = PolicyID (artifactScriptHash (observerHashProof (scriptsObservers (deploymentScripts deployment))))
            proofHolder = payerAddress (walletOf 0x44)
            proofOutput deployment name = mkBasicTxOut proofHolder (MaryValue (Coin 2_000_000) (MultiAsset (Map.singleton (proofPolicy deployment) (Map.singleton name 1))))
            blanked tx = tx & witsTxL . rdmrsTxWitsL %~ (\(Redeemers m) -> Redeemers (Map.map (\(Data d, units) -> (Data (emptied d), units)) m))
            emptied = \case
                PLC.Constr 0 [application, PLC.List entries] -> PLC.Constr 0 [application, PLC.List (map entry entries)]
                other -> other
            entry = \case
                PLC.Constr 0 [index, PLC.Constr 0 (PLC.B _ : rest)] -> PLC.Constr 0 [index, PLC.Constr 0 (PLC.B "" : rest)]
                other -> other
            unclaimed tx = tx & witsTxL . rdmrsTxWitsL %~ (\(Redeemers m) -> Redeemers (Map.map (\(Data d, units) -> (Data (noEntries d), units)) m))
            noEntries = \case
                PLC.Constr 0 [application, PLC.List _] -> PLC.Constr 0 [application, PLC.List []]
                other -> other
            -- the transaction that makes the proof output: it mints the token (the quantity given) under the opening and creates the output
            maker deployment name quantity opening raw =
                mkBasicTx
                    ( mkBasicTxBody
                        & mintTxBodyL .~ MultiAsset (Map.singleton (proofPolicy deployment) (Map.singleton name quantity))
                        & outputsTxBodyL .~ StrictSeq.fromList [proofOutput deployment name]
                    )
                    & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.singleton (ConwayMinting (AsIx 0)) (Data (hashProofMintData opening raw), ExUnits 0 0))
            -- what the booking spends and what the history of the proof's token shows, each as the case needs
            scenario w deployment variation = (\(event, written, _) -> (event, written)) <$> scenarioWith w deployment variation
            scenarioWith w deployment variation = do
                inline <- writerOf deployment (providerOf [wHolding w] (shownBy w [wFold w] [wBooking w, wFold w])) identifier (fst (wHolding w))
                event <- case inline of
                    Right [bytes] -> pure bytes
                    other -> fail ("the inline evidence of the fixture: " <> show (fmap length other))
                raw <- maybe (fail "a raw identifier") pure (aidDigest identifier)
                let name = AssetName (SBS.toShort (proofTokenName event raw))
                    name2 = AssetName (SBS.toShort "another proof")
                    opening = if variation `elem` [WrongOpening, DownAndAnotherIdentifier] then "not the event" else event
                    quantity = if variation == Burning then -1 else 1
                    made = maker deployment name quantity opening raw
                    other = maker deployment name 1 event raw & bodyTxL . mintTxBodyL .~ MultiAsset (Map.singleton (proofPolicy deployment) (Map.singleton name 1)) & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.singleton (ConwayMinting (AsIx 0)) (Data (hashProofMintData event raw), ExUnits 0 5))
                    transfer from = mkBasicTx (mkBasicTxBody & inputsTxBodyL .~ Set.singleton from & outputsTxBodyL .~ StrictSeq.fromList [proofOutput deployment name]) :: ConwayTx
                    t1 = transfer (fst (outputAt made 0))
                    t2 = transfer (fst (outputAt t1 0))
                    ghost = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList [proofOutput deployment name]) :: ConwayTx
                    chain n = scanl (\previous _ -> transfer (fst (outputAt previous 0))) made [1 .. n :: Int]
                    -- the cycle: two entries of the history that spend each other's output, neither of them the live checkpoint's transaction
                    refA = TxIn (txIdTx t1) (TxIx 3)
                    refB = TxIn (txIdTx t2) (TxIx 4)
                    forgedOutput = proofOutput deployment name :: TxOut ConwayEra
                    forged (TxIn identity index) spends = (historical ghost []){historicalId = identity, createdOutputs = [(TxIn identity index, forgedOutput)], spentOutputs = [(spends, forgedOutput)]}
                    cycleEntries closing = [forged refA refB, forged refB closing, historical made []]
                    consumedProof = case variation of
                        Transferred1 -> outputAt t1 0
                        Transferred2 -> outputAt t2 0
                        NoIssuance -> outputAt ghost 0
                        BrokenLineage -> outputAt t1 0
                        TransferredBy n -> outputAt (chain n !! n) 0
                        Cycle -> (refA, forgedOutput)
                        CycleControl -> (refA, forgedOutput)
                        ElsewhereOutput -> (TxIn (historicalId (wFold w)) (TxIx 7), proofOutput deployment name)
                        UnshownMaker -> (TxIn (historicalId (wFold w)) (TxIx 8), proofOutput deployment name)
                        MakerWithoutThatOutput -> (TxIn (txIdTx made) (TxIx 5), proofOutput deployment name)
                        _ -> outputAt made 0
                    -- a booking can spend several hash proofs: a second one, of another token, whose history the provider may not serve
                    otherProof = (TxIn (historicalId (wFold w)) (TxIx 9), proofOutput deployment name2)
                    spentProofs = case variation of
                        OneDownAfter -> [consumedProof, otherProof]
                        OneDownBefore -> [otherProof, consumedProof]
                        BothDown -> [consumedProof, otherProof]
                        DownAndAnotherIdentifier -> [consumedProof, otherProof]
                        _ -> [consumedProof]
                    booking0 = blanked (historicalTx (wBooking w))
                    booking' = (wBooking w){historicalTx = (if variation == MissingClaim then unclaimed (historicalTx (wBooking w)) else booking0) & bodyTxL . inputsTxBodyL .~ Set.fromList (map fst spentProofs), spentOutputs = spentProofs}
                    minters = case variation of
                        UnshownMaker -> [historical other []]
                        NoHistory -> []
                        Transferred1 -> [historical made [], historical t1 [outputAt made 0]]
                        Transferred2 -> [historical made [], historical t1 [outputAt made 0], historical t2 [outputAt t1 0]]
                        NoIssuance -> [historical ghost []]
                        BrokenLineage -> [historical t1 [outputAt made 0]]
                        TransferredBy n -> [historical tx [outputAt previous 0] | (previous, tx) <- zip (chain n) (drop 1 (chain n))] <> [historical made []]
                        Cycle -> cycleEntries refA
                        CycleControl -> cycleEntries (fst (outputAt made 0))
                        _ -> [historical made []]
                    -- the archive holds every transaction shown, and a maker of each output the booking spends, in the place its reference names
                    producer (TxIn identity (TxIx at), out) =
                        let padded = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList (replicate (fromIntegral at) out <> [out])) :: ConwayTx
                         in (historical padded []){historicalId = identity}
                    shown asset
                        | asset == archiveKey = ((map producer spentProofs <> minters) <>) <$> shownBy w [wFold w] [booking', wFold w] asset
                        | variation == ProviderDown && asset == (proofPolicy deployment, name) = Left (HistoryReadFailure (BackendReadFailure "the provider is down"))
                        | variation `elem` [OneDownAfter, OneDownBefore, BothDown, DownAndAnotherIdentifier] && asset == (proofPolicy deployment, name2) = Left (HistoryReadFailure (BackendReadFailure "the provider is down"))
                        | variation == BothDown && asset == (proofPolicy deployment, name) = Left (HistoryReadFailure (BackendReadFailure "the provider is down"))
                        | asset == (proofPolicy deployment, name) = Right minters
                        | otherwise = shownBy w [wFold w] [booking', wFold w] asset
                written <- writerOf deployment (providerOf [wHolding w] shown) identifier (fst (wHolding w))
                let lastReached = fst (case variation of BrokenLineage -> outputAt made 0; _ -> consumedProof)
                pure (event, written, lastReached)
        it "is recovered from the transaction that made the consumed proof output, which issues the token positively under an opening that binds it" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment Honest
            written `shouldBe` Right [event]
        it "is refused when the opening does not bind the proof's name" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment WrongOpening
            written `shouldSatisfy` absent
        it "is refused when the transaction that made the proof output does not issue its token: a burn is no issuance" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment Burning
            written `shouldSatisfy` absent
        it "is refused when the history of the token shows a transaction that is not the one that made the consumed output" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment UnshownMaker
            written `shouldSatisfy` absent
        it "is refused when the transaction that made the proof is shown and does not create the output the booking consumed" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment MakerWithoutThatOutput
            written `shouldSatisfy` absent
        it "is refused when the maker is shown and does not create the output the booking consumed: a name that matches elsewhere is no evidence" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment ElsewhereOutput
            written `shouldSatisfy` absent
        it "follows the exact consumed output through one transfer to the issuance of the token" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment Transferred1
            written `shouldBe` Right [event]
        it "follows it through two transfers" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment Transferred2
            written `shouldBe` Right [event]
        it "is refused when the token reached the output without a valid issuance: the transaction that made it neither issues the token nor spends an output that holds it" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written, reached) <- scenarioWith w deployment NoIssuance
            written `shouldSatisfy` namingBoth w reached "without a valid issuance"
        it "is refused when the lineage breaks, naming the checkpoint and the last output reached: a transfer whose predecessor the history does not show" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written, reached) <- scenarioWith w deployment BrokenLineage
            written `shouldSatisfy` namingBoth w reached "incomplete"
        it "accepts a valid proof however many times it was transferred: 33 transfers" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment (TransferredBy 33)
            written `shouldBe` Right [event]
        it "accepts it at 40 transfers: no cutoff" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment (TransferredBy 40)
            written `shouldBe` Right [event]
        it "is refused as a cycle when the lineage meets an output reference twice, naming the checkpoint and the last output reached" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written, reached) <- scenarioWith w deployment Cycle
            -- the two references are different values, so each diagnostic role is tested on its own
            reached `shouldNotBe` fst (wHolding w)
            written `shouldSatisfy` refusalHas "cycle"
            written `shouldSatisfy` refusalHas ("checkpoint " <> spelled (fst (wHolding w)) <> " stops")
            written `shouldSatisfy` refusalHas ("stops at the output " <> spelled reached <> ":")
        it "accepts the same two transfers when the second spends the issuance and not the first: the control of the cycle" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (event, written) <- scenario w deployment CycleControl
            written `shouldBe` Right [event]
        it "is the provider that cannot be reached, not an absence of evidence, when the provider cannot give the history of the token" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written, _) <- scenarioWith w deployment ProviderDown
            written `shouldSatisfy` either (\case WriterProviderDown inner -> "the provider is down" `isInfixOf` show inner; _ -> False) (const False)
        it "says the provider could not be read, naming both outputs as TXID#N and nothing of the program, when the history of the consumed proof is lost after the checkpoint and the booking were read" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written, reached) <- scenarioWith w deployment ProviderDown
            either renderWriterMissing (const "written") written
                `shouldBe` ("the provider could not be read: the proof lineage of checkpoint " <> spelled (fst (wHolding w)) <> " stops at the output " <> spelled reached <> ": the hash proof's history is not shown, so the lineage is incomplete: the read of the booking-evidence failed: the history could not be read; " <> quoted "the provider is down")
        forM_ [("after", OneDownAfter), ("before", OneDownBefore)] $ \(order, variation) ->
            it ("is recovered from the proof whose history is served when the history of another proof the booking spends is down, as it is when the other is served (the down one is " <> order <> ")") $ do
                w <- worldOf "reference:I02"
                deployment <- attestedOf w
                (event, written) <- scenario w deployment variation
                written `shouldBe` Right [event]
        it "is the provider that is down when the history of the identifier's own proof cannot be read and the history that is read shows no opening that serves this identifier" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment DownAndAnotherIdentifier
            written `shouldSatisfy` either (\case WriterProviderDown _ -> True; _ -> False) (const False)
        it "is the provider that is down when no history of the proofs the booking spends can be read" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment BothDown
            written `shouldSatisfy` either (\case WriterProviderDown _ -> True; _ -> False) (const False)
        it "is refused when the history of the proof's token shows nothing" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment NoHistory
            written `shouldSatisfy` absent
        it "tells a missing claim from reliance on a proof: no Issue entry at the request's output index relies on nothing, whatever proof is spent" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            (_, written) <- scenario w deployment MissingClaim
            written `shouldSatisfy` either (\case WriterEvidenceAbsent why -> "nothing is claimed" `isInfixOf` why; _ -> False) (const False)
        it "is refused when the booking spends no hash proof" $ do
            w <- worldOf "reference:I02"
            deployment <- attestedOf w
            let emptiedBooking = (wBooking w){historicalTx = blanked (historicalTx (wBooking w)) & bodyTxL . inputsTxBodyL .~ Set.empty}
            writerOf deployment (providerOf [wHolding w] (shownBy w [wFold w] [emptiedBooking, wFold w])) identifier (fst (wHolding w))
                >>= (`shouldSatisfy` absent)

data ProofCase = Honest | WrongOpening | Burning | UnshownMaker | MakerWithoutThatOutput | ElsewhereOutput | NoHistory | MissingClaim | Transferred1 | Transferred2 | NoIssuance | BrokenLineage | TransferredBy Int | Cycle | CycleControl | ProviderDown | OneDownAfter | OneDownBefore | BothDown | DownAndAnotherIdentifier
    deriving stock (Eq)

-- | A refusal that names the live checkpoint, the last output reached and says why.
namingBoth :: World -> TxIn -> String -> Either WriterMissing [ByteString] -> Bool
namingBoth w reached why = refusalHas why <&&> refusalHas ("checkpoint " <> spelled (fst (wHolding w)) <> " stops") <&&> refusalHas ("stops at the output " <> spelled reached <> ":")
  where
    (p <&&> q) x = p x && q x

-- | An output as a person reads it: the transaction id, @#@ and the output's index.
spelled :: TxIn -> String
spelled (TxIn txId (TxIx index)) = T.unpack (renderTransactionId txId) <> "#" <> show index

-- | A refusal of the writer whose text holds the given words.
refusalHas :: String -> Either WriterMissing [ByteString] -> Bool
refusalHas fragment = either (\case WriterEvidenceAbsent message -> fragment `isInfixOf` message; _ -> False) (const False)
