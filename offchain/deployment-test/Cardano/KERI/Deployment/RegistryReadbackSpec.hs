{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# OPTIONS_GHC -Wno-incomplete-record-updates #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryReadbackSpec
Description : The checkpoint of a booked identifier, read back through a ledger provider

The provider here serves the transactions the builders wrote: the booking
that created the request, the fold that consumed it and the checkpoint the fold
delivered. The three identifiers of the December rows (a non-transferable and a
transferable key-derived prefix, and a self-addressing one) are read by the
identifier exactly as signed; the answer carries the stored identifier and keys
as spelled, the references that tie them to the booking, and the inception
digest recomputed from the signed bytes in that booking's evidence. A provider
that cannot show a link returns the stored state marked not linked and names the
link; it never supplies a digest.
-}
module Cardano.KERI.Deployment.RegistryReadbackSpec (
    spec,
    World (..),
    worldOf,
    movedWorld,
    attestedOf,
    releasedOf,
    historical,
    movedTx,
    advanceTo,
    Form (..),
    freezes,
    topsUp,
    suspends,
    settles,
    resolvesBy,
    refutesEarlierBy,
    Move (..),
    Leaves (..),
    advanceAction,
    freezeAction,
    topUpAction,
    worldAt,
    honest,
    providerOf,
    shownBy,
    archiveKey,
    rows,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..), RegistrationData (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), CheckpointDatumV2 (..), KeyMaterial (..), checkpointDatumFromData, checkpointDatumToData)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), RecordedRotation (..), SuspensionClaim (..), recordedDatumFromData, recordedDatumToData, recordedLive)
import Cardano.KERI.AID.Checkpoint.Wire (advanceAttestedSpendRedeemerData, advanceSpendRedeemerData, freezeAttestedSpendRedeemerData, freezeSpendRedeemerData, refuteEarlierSpendRedeemerData, settleSpendRedeemerData, suspendSpendRedeemerData, topUpSpendRedeemerData)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), inceptionFromEvent)
import Cardano.KERI.Deployment.RecordedHistory (archiveOf)
import Cardano.KERI.Deployment.ReferenceInception (Reference (..), loadReferences, pick, respell)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Advance (WriterMissing (..), renderWriterMissing)
import Cardano.KERI.Deployment.Registry.Chain (exportKey)
import Cardano.KERI.Deployment.Registry.Readback (
    Link (..),
    LinkFailure (..),
    Linked (..),
    Readback (..),
    Transition (..),
    TransitionEvidence (..),
    TransitionKind (..),
    readCheckpoint,
    signedDigest,
    writerOf,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Registration (approval)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), activeTokenName, applicationPolicyId, deploymentScripts, statePolicyId)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (
    Scenario (..),
    foldAt,
    scenarioOf,
 )
import Cardano.KERI.Deployment.RegistryTestSupport (namesNothingOfTheProgram)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (deposit, load, outputAt, outputsOf, producedBy)
import Cardano.KERI.Deployment.Script (loadBlueprint, refutationRule)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), ExUnits (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, mkBasicTxBody, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.Data (Datum (NoDatum))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM, forM_)
import Control.Tracer (nullTracer)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.List (isInfixOf, isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text.Encoding qualified as TE
import KERI.CESR (qb64Aid)
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.Evidence (Evidenced (..), NoWitness, SessionBinding (..), SessionId (..))
import Singular.Registry.LedgerProvider (
    HistoricalTransaction (..),
    HistoryFailure (..),
    Network (..),
    OutputQuery (..),
    PathEnd (..),
    ReadFailure (..),
    Session (..),
    TokenPath (..),
 )
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import System.Environment (getEnv)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldContain, shouldReturn, shouldSatisfy)

-- | One booked and folded identifier, with the transactions the builders wrote for it.
data World = World
    { wScenario :: Scenario
    , wBooking :: HistoricalTransaction
    , wFold :: HistoricalTransaction
    , wHolding :: (TxIn, TxOut ConwayEra)
    , wActive :: (PolicyID, AssetName)
    , wApproval :: (PolicyID, AssetName)
    }

worldOf :: FilePath -> IO World
worldOf name = worldAt [(name, deposit)] 0

{- | The world of the request at an output position of a booking of several requests: the
fold that consumed that position's output, and the approval and active token of its record.
-}
worldAt :: [(FilePath, Integer)] -> Int -> IO World
worldAt shapes position = do
    s <- scenarioOf shapes
    foldTx <- foldAt s position
    let booking = scBooking s
        record = scRecords s !! position
        registry = scRegistry s
        scripts = deploymentScripts registry
        active = (statePolicyId registry, AssetName (SBS.toShort (activeTokenName (scriptsRegistry scripts) (requestKey record))))
        -- Singular's fold does not put the holding first: it is the output that carries the key's active token
        holdsActive :: TxOut ConwayEra -> Bool
        holdsActive out =
            let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
             in (Map.lookup (fst active) assets >>= Map.lookup (snd active)) == Just 1
    holdingIndex <- case [ix | (ix, out) <- zip [0 ..] (outputsOf foldTx), holdsActive out] of
        [ix] -> pure ix
        other -> fail ("not one output carrying the active token: " <> show (length other))
    pure
        World
            { wScenario = s
            , wBooking = historical booking []
            , wFold = historical foldTx [outputAt booking position]
            , wHolding = outputAt foldTx holdingIndex
            , wActive =
                ( statePolicyId registry
                , AssetName (SBS.toShort (activeTokenName (scriptsRegistry scripts) (requestKey record)))
                )
            , wApproval = (applicationPolicyId registry, AssetName (SBS.toShort (approval record)))
            }

historical :: ConwayTx -> [(TxIn, TxOut ConwayEra)] -> HistoricalTransaction
historical tx spent =
    HistoricalTransaction
        { historicalId = txIdTx tx
        , historicalCbor = mempty
        , historicalTx = tx
        , spentOutputs = spent
        , referenceOutputs = []
        , createdOutputs = producedBy tx
        , scriptValid = True
        }

{- | The key under which a provider of this fixture is asked for its archive: every transaction it holds, read by id.
No token has this policy.
-}
archiveKey :: (PolicyID, AssetName)
archiveKey = (PolicyID (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 0x5a)))), AssetName (SBS.toShort "archive"))

-- | The provider of a world, with the transactions it shows for each asset. Read by id it serves what it shows for the key of its archive.
providerOf ::
    [(TxIn, TxOut ConwayEra)] ->
    ((PolicyID, AssetName) -> Either HistoryFailure [HistoricalTransaction]) ->
    Session NoWitness IO
providerOf holders shown =
    Session
        { sessionNetwork = Network 42
        , sessionId = SessionId "readback-test"
        , sessionBinding = Unbound
        , sessionTracer = nullTracer
        , sessionEvaluated = \_ -> pure ()
        , servedNetwork = unavailable
        , outputs = \case
            HoldingAsset _ -> pure (Right (Evidenced holders Nothing))
            _ -> unavailable
        , protocolParameters = unavailable
        , tipObservation = unavailable
        , networkTime = unavailable
        , scriptRegistered = const unavailable
        , mintRecord = const unavailable
        , tokenPath = \asset _ -> pure ((\steps -> TokenPath{pathEnd = MintReached, pathSteps = steps}) <$> shown asset)
        , inclusion = const unavailable
        , transactions = \ids -> either (pure . Left) (`archiveOf` ids) (shown archiveKey)
        , referencedOutputs = const unavailable
        }
  where
    unavailable = pure (Left (BackendReadFailure "not served by this provider"))

-- | The honest provider of a world: every transaction the chain holds for the two tokens.
honest :: World -> Session NoWitness IO
honest w = providerOf [wHolding w] (shownBy w [wFold w] [wBooking w, wFold w])

shownBy ::
    World ->
    [HistoricalTransaction] ->
    [HistoricalTransaction] ->
    (PolicyID, AssetName) ->
    Either HistoryFailure [HistoricalTransaction]
shownBy w active approvals asset
    | asset == archiveKey = Right (active <> approvals)
    | asset == wActive w = Right active
    | asset == wApproval w = Right approvals
    | otherwise = Right []

readOf :: World -> Session NoWitness IO -> ByteString -> IO (Either ReadFailure (Maybe Readback))
readOf w = readCheckpoint (scRegistry (wScenario w))

rows :: [(FilePath, ByteString, [ByteString], ByteString)]
rows =
    [
        ( "case:B empty"
        , "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
        , ["BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"]
        , "EIgvoqHwq-DpO8FStujY-u5MDe1JjChiQssTtgBG208B"
        )
    ,
        ( "reference:I01"
        , "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
        , ["DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"]
        , "EFdfRKDdnvl3KoYGilKKR8p_ukC4sKLuf8YMJDPT9_8c"
        )
    ,
        ( "reference:I02"
        , "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
        ,
            [ "DNFWz8AsxHPcZFy7tIswi1cYEG96zmZQVkdz8gQIdzIL"
            , "DCtQH-bOQ4L7ywz_P_uuT_pSKAWce7H6PB_sKuy7b3_R"
            , "DHsjDyW82DiCth5DZhxzn_zJ7PeOPpTFW3zJ-FLXbD09"
            ]
        , "EEnwnQUz696trMrSNOKKH9b2CKz5xTF-fgCquWHuiLgA"
        )
    ]

spec :: Spec
spec = describe "the checkpoint of a booked identifier, read through a ledger provider" $ do
    describe "the stored identifier and keys, and the chain of evidence" $
        mapM_
            ( \(name, aid, keys, said) -> it (show name) $ do
                w <- worldOf name
                let booking = historicalId (wBooking w)
                result <- readOf w (honest w) aid
                case result of
                    Right (Just rb) -> do
                        readbackIdentifier rb `shouldBe` aid
                        readbackKeys rb `shouldBe` keys
                        readbackCheckpoint rb `shouldBe` fst (wHolding w)
                        fmap
                            (\l -> (linkedFold l, linkedPending l, linkedBooking l, linkedIndex l, qb64Aid (linkedDigest l)))
                            (readbackLinks rb)
                            `shouldBe` Right (historicalId (wFold w), TxIn booking (TxIx 0), booking, 0, said)
                    other -> fail ("a checkpoint was expected: " <> show (fmap (fmap readbackIdentifier) other))
            )
            rows
    describe "a weighted future declaration of draft #600 is booked, folded and read back" $
        mapM_
            ( \name -> it name $ do
                w <- worldOf name
                export <- load name
                let aid = exportKey export
                result <- readOf w (honest w) aid
                case result of
                    Right (Just rb) -> do
                        readbackIdentifier rb `shouldBe` aid
                        fmap linkedBooking (readbackLinks rb) `shouldBe` Right (historicalId (wBooking w))
                    other -> fail ("a checkpoint was expected: " <> show (fmap (fmap readbackIdentifier) other))
            )
            ["future:D next unreduced", "future:D next partial coverage"]
    describe "a request that is not at the first output of its booking" $ do
        it "is read at its own output index, with its own evidence among the two the booking issues" $ do
            let shapes = [("case:B empty", deposit), ("reference:I01", deposit + 7_000_000)]
                aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            w <- worldAt shapes 1
            result <- readOf w (honest w) aid
            case result of
                Right (Just rb) -> do
                    readbackIdentifier rb `shouldBe` aid
                    fmap (\l -> (linkedIndex l, linkedPending l, qb64Aid (linkedDigest l))) (readbackLinks rb)
                        `shouldBe` Right (1, TxIn (historicalId (wBooking w)) (TxIx 1), "EFdfRKDdnvl3KoYGilKKR8p_ukC4sKLuf8YMJDPT9_8c")
                other -> fail ("a checkpoint was expected: " <> show (fmap (fmap readbackIdentifier) other))
        it "does not take the evidence of the other request of the booking" $ do
            let shapes = [("case:B empty", deposit), ("reference:I01", deposit + 7_000_000)]
            w <- worldAt shapes 1
            result <- readOf w (honest w) "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            fmap (fmap (fmap (qb64Aid . linkedDigest) . readbackLinks)) result
                `shouldBe` Right (Just (Right "EFdfRKDdnvl3KoYGilKKR8p_ukC4sKLuf8YMJDPT9_8c"))
    describe "the booking transaction is read by the id the request names" $ do
        it "links when the history of the approval token cannot be read at all: the booking is not looked for in it" $ do
            w <- worldOf "reference:I01"
            let provider = providerOf [wHolding w] $ \asset ->
                    if asset == wApproval w
                        then Left (HistoryReadFailure (BackendReadFailure "the approval token has no history to read"))
                        else shownBy w [wFold w] [wBooking w, wFold w] asset
            result <- readOf w provider "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            fmap (fmap (fmap linkedBooking . readbackLinks)) result
                `shouldBe` Right (Just (Right (historicalId (wBooking w))))
    describe "a checkpoint moved after its fold, each move classified by its complete action and its datums, against the model" $ do
        let aid = "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw"
            readUnder pickDeployment moves = do
                (w, shown, latest) <- movedWorld moves
                deployment <- pickDeployment w
                readCheckpoint deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) aid
            kinds moves = transitionsOf <$> readUnder attestedOf moves
            -- the action of an earlier rotation and the claimed number as a bound are the rule of release 0.15.0
            kindsReleased moves = transitionsOf <$> readUnder releasedOf moves
            unclassifiedAs reason = \case
                Right [(UnclassifiedMove why, _)] -> reason `isInfixOf` why
                _ -> False
            invalidEvidence = \case
                Right [(UnclassifiedMove _, InvalidEvidence)] -> True
                _ -> False
            lastUnclassifiedAs reason = \case
                Right found@(_ : _) -> case last found of
                    (UnclassifiedMove why, _) -> reason `isInfixOf` why
                    _ -> False
                _ -> False
            -- the second move of the history is the one left unclassified
            secondUnclassifiedAs reason = \case
                Right (_ : (UnclassifiedMove why, _) : _) -> reason `isInfixOf` why
                _ -> False
            allInvalidEvidence = \case
                Right found -> not (null found) && all (\(kind, basis) -> basis == InvalidEvidence && case kind of UnclassifiedMove _ -> True; _ -> False) found
                _ -> False
            allUnclassifiedAs reasons = \case
                Right found ->
                    length found == length reasons
                        && and [reason `isInfixOf` why | ((UnclassifiedMove why, _), reason) <- zip found reasons]
                        && all (\(kind, _) -> case kind of UnclassifiedMove _ -> True; _ -> False) found
                _ -> False
        it "links two Advances, oldest first, to the fold, the booking and the inception" $ do
            (w, shown, latest) <- movedWorld [advanceTo Attested 1, advanceTo Attested 2]
            deployment <- attestedOf w
            result <- readCheckpoint deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) aid
            transitionsOf result `shouldBe` Right [(AdvanceMove, RedeemerAndDatums), (AdvanceMove, RedeemerAndDatums)]
            fmap (fmap readbackCheckpoint) result `shouldBe` Right (Just (fst latest))
            fmap (fmap (fmap (\l -> (linkedFold l, linkedBooking l)) . readbackLinks)) result
                `shouldBe` Right (Just (Right (historicalId (wFold w), historicalId (wBooking w))))
        it "reads an Advance under Deposit that unfreezes a frozen checkpoint as an Advance" $
            kinds [freezes Attested, advanceDepositing Attested 1] `shouldReturn` Right [(FreezeMove, RedeemerAndDatums), (AdvanceMove, RedeemerAndDatums)]
        it "reads a Freeze that keeps the sequence and the active asset as a Freeze, beside the Advance, and never as an Advance" $
            kinds [advanceTo Attested 1, freezes Attested] `shouldReturn` Right [(AdvanceMove, RedeemerAndDatums), (FreezeMove, RedeemerAndDatums)]
        it "reads a Freeze straight after the fold as a Freeze" $
            kinds [freezes Attested] `shouldReturn` Right [(FreezeMove, RedeemerAndDatums)]
        it "reads a valid TopUp as a TopUp: the mark is set and nothing else changes" $
            kinds [topsUp] `shouldReturn` Right [(TopUpMove, RedeemerAndDatums)]
        it "leaves a TopUp unclassified when the datum it leaves changed the sequence, the epoch, or left the mark clear" $ do
            kinds [Move (Just (topUpAction 5)) (Edit (\l -> l{lvSn = lvSn l + 1, lvToppedUp = True}))] >>= (`shouldSatisfy` unclassifiedAs "changes more than the top-up mark")
            kinds [Move (Just (topUpAction 5)) (Edit (\l -> l{lvEpoch = lvEpoch l + 1, lvToppedUp = True}))] >>= (`shouldSatisfy` unclassifiedAs "changes more than the top-up mark")
            kinds [Move (Just (topUpAction 5)) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "changes more than the top-up mark")
        it "reads a Suspend, the Settle of its claim and the advance that lifts the suspension, each against the record it leaves" $
            kinds [suspends, settles, resolvesBy 2]
                `shouldReturn` Right [(SuspendMove, RedeemerAndDatums), (SettleMove, RedeemerAndDatums), (AdvanceMove, RedeemerAndDatums)]
        it "by the rule of release 0.15.0, reads the advance of a claimed checkpoint to the claimed sequence as an Advance, and an earlier one as a RefuteEarlier" $ do
            kindsReleased [suspends, resolvesBy 2] `shouldReturn` Right [(SuspendMove, RedeemerAndDatums), (AdvanceMove, RedeemerAndDatums)]
            kindsReleased [suspends, refutesEarlierBy 1]
                `shouldReturn` Right [(SuspendMove, RedeemerAndDatums), (RefuteEarlierMove, RedeemerAndDatums)]
            kindsReleased [suspends, refutesEarlierBy 2] >>= (`shouldSatisfy` lastUnclassifiedAs "earlier than the claimed one")
            forM_ [1, 3] $ \delta ->
                kindsReleased [suspends, resolvesBy delta] >>= (`shouldSatisfy` lastUnclassifiedAs "does not reach the claimed sequence")
        it "by the rule of these sources, reads the advance of a claimed checkpoint below, at and above the claimed sequence as an Advance" $
            forM_ [1, 2, 3] $ \delta ->
                kinds [suspends, resolvesBy delta]
                    `shouldReturn` Right [(SuspendMove, RedeemerAndDatums), (AdvanceMove, RedeemerAndDatums)]
        it "by the rule of these sources, holds the action of an earlier rotation for evidence against itself: no transaction of the chain can carry it" $ do
            found <- kinds [suspends, refutesEarlierBy 1] >>= either fail pure
            case found of
                [(SuspendMove, RedeemerAndDatums), (UnclassifiedMove why, InvalidEvidence)] -> do
                    why `shouldContain` "no transaction of the chain can carry it"
                    namesNothingOfTheProgram ["reason: " <> why]
                other -> expectationFailure (show other)
        it "by the rule of these sources, still leaves an advance below the claimed sequence unclassified when its successor changes the identifier or keeps a mark" $ do
            let advances edit = Move (Just (advanceAction Attested 0)) (Rewrite (\r -> withFacts (rotatedBy 1 r) edit))
                restores = Move (Just (topUpAction 5)) (Rewrite (\r -> withFacts r (\l -> l{lvAid = aid})))
            kinds [suspends, advances (\l -> l{lvAid = "another identifier"}), restores]
                >>= (`shouldSatisfy` secondUnclassifiedAs "changes the identifier, the birth time or the refund address")
            kinds [suspends, advances (\l -> l{lvToppedUp = True})] >>= (`shouldSatisfy` lastUnclassifiedAs "poison or the top-up mark set")
        it "leaves an earlier refutation or an advance of a claimed checkpoint unclassified when its successor changes the identifier, the birth time or the refund address"
            $ forM_
                [ \l -> l{lvAid = "another identifier"}
                , \l -> l{lvBornAt = lvBornAt l + 1}
                , \l -> l{lvRefundTo = BS.replicate 29 4}
                ]
            $ \change -> do
                -- a last move puts the identifier back, so that the holder still shows the identifier the readback reads
                let restores = Move (Just (topUpAction 5)) (Rewrite (\r -> withFacts r (\l -> l{lvAid = aid})))
                kindsReleased [suspends, Move (Just (refuteEarlierSpendRedeemerData 1 0)) (Rewrite (\r -> withFacts (rotatedBy 1 r) change)), restores]
                    >>= (`shouldSatisfy` secondUnclassifiedAs "changes the identifier, the birth time or the refund address")
                kindsReleased [suspends, Move (Just (advanceAction Attested 0)) (Rewrite (\r -> withFacts (rotatedBy 2 r) change)), restores]
                    >>= (`shouldSatisfy` secondUnclassifiedAs "changes the identifier, the birth time or the refund address")
        it "leaves an earlier refutation unclassified when its successor flips the frozen flag or keeps the top-up mark or the poison" $ do
            let refutes edit = Move (Just (refuteEarlierSpendRedeemerData 1 0)) (Rewrite (\r -> withFacts (rotatedBy 1 r) edit))
            kindsReleased [suspends, refutes (\l -> l{lvFrozen = True})] >>= (`shouldSatisfy` lastUnclassifiedAs "changes the frozen flag")
            kindsReleased [suspends, refutes (\l -> l{lvToppedUp = True})] >>= (`shouldSatisfy` lastUnclassifiedAs "poison or the top-up mark set")
            kindsReleased [suspends, refutes (\l -> l{lvPoisoned = True})] >>= (`shouldSatisfy` lastUnclassifiedAs "poison or the top-up mark set")
            kindsReleased [suspends, Move (Just (advanceAction Attested 0)) (Rewrite (\r -> withFacts (rotatedBy 2 r) (\l -> l{lvToppedUp = True})))]
                >>= (`shouldSatisfy` lastUnclassifiedAs "poison or the top-up mark set")
        it "leaves a Suspend or a Settle unclassified when it changes the facts or records another rotation" $ do
            kinds [Move (Just (suspendSpendRedeemerData 0)) (Rewrite (\r -> CheckpointClaimedDatum (recordedLive r){lvEpoch = lvEpoch (recordedLive r) + 1} (SuspensionClaim "x" 5 "y" 1 1)))]
                >>= (`shouldSatisfy` unclassifiedAs "changes the facts")
            kinds [suspends, Move (Just (settleSpendRedeemerData 1 0)) (Rewrite (\case CheckpointClaimedDatum l c -> CheckpointSuspendedDatum l (RecordedRotation (scSn c) "z"); other -> other))]
                >>= (`shouldSatisfy` lastUnclassifiedAs "another rotation")
        it "reads a TopUp of a claimed checkpoint as a TopUp only when the claim is kept byte for byte" $ do
            kinds [suspends, Move (Just (topUpAction 5)) marksRecord]
                `shouldReturn` Right [(SuspendMove, RedeemerAndDatums), (TopUpMove, RedeemerAndDatums)]
            kinds [suspends, Move (Just (topUpAction 5)) (Rewrite (\r -> case markedRecord r of CheckpointClaimedDatum l c -> CheckpointClaimedDatum l c{scDigest = "q"}; other -> other))]
                >>= (`shouldSatisfy` lastUnclassifiedAs "changes more than the top-up mark")
        it "leaves a TopUp of an already marked checkpoint unclassified" $
            kinds [topsUp, topsUp] >>= (`shouldSatisfy` either (const False) (\ts -> map fst ts == [TopUpMove, UnclassifiedMove "the top-up is of a checkpoint already marked"]))
        it "leaves a Freeze unclassified when it changed the epoch or the keys, left the checkpoint unfrozen, or froze a frozen one" $ do
            kinds [Move (Just (freezeAction Attested 0)) (Edit (\l -> l{lvFrozen = True, lvEpoch = lvEpoch l + 1}))] >>= (`shouldSatisfy` unclassifiedAs "changes more than the frozen flag")
            kinds [Move (Just (freezeAction Attested 0)) (Edit (\l -> l{lvFrozen = True, lvKeys = (lvKeys l){kmCurKeys = []}}))] >>= (`shouldSatisfy` unclassifiedAs "changes more than the frozen flag")
            kinds [Move (Just (freezeAction Attested 0)) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "changes more than the frozen flag")
            kinds [freezes Attested, freezes Attested] >>= (`shouldSatisfy` either (const False) (\ts -> map fst ts == [FreezeMove, UnclassifiedMove "the Freeze is of a checkpoint already frozen"]))
        it "leaves an Advance unclassified when the sequence is not later, the epoch is not the next, a mark stays set, or the bond rule is broken" $ do
            kinds [Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvEpoch = lvEpoch l + 1}))] >>= (`shouldSatisfy` unclassifiedAs "later native sequence")
            kinds [Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvSn = lvSn l + 1}))] >>= (`shouldSatisfy` unclassifiedAs "next epoch")
            kinds [Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1, lvToppedUp = True}))] >>= (`shouldSatisfy` unclassifiedAs "poison or the top-up mark")
            kinds [Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1, lvFrozen = True}))] >>= (`shouldSatisfy` unclassifiedAs "under Keep changes the frozen flag")
            kinds [freezes Attested, Move (Just (advanceAction Attested 0)) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1}))] >>= (`shouldSatisfy` either (const False) (\ts -> map fst ts == [FreezeMove, AdvanceMove]))
            kinds [freezes Attested, Move (Just (advanceDepositAction Attested 0)) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1}))] >>= (`shouldSatisfy` either (const False) (\ts -> map fst ts == [FreezeMove, UnclassifiedMove "the Advance under Deposit leaves the checkpoint frozen"]))
        it "gives no reason for an unclassified move that holds a name of the program" $ do
            let refutes edit = Move (Just (refuteEarlierSpendRedeemerData 1 0)) (Rewrite (\r -> withFacts (rotatedBy 1 r) edit))
            reasons <-
                forM
                    [ [topsUp, topsUp]
                    , [Move (Just (topUpAction 5)) (Edit id)]
                    , [suspends, refutesEarlierBy 2]
                    , [refutesEarlierBy 1]
                    , [suspends, refutesEarlierBy 0]
                    , [suspends, refutes (\l -> l{lvEpoch = lvEpoch l + 1})]
                    , [suspends, refutes (\l -> l{lvFrozen = True})]
                    , [suspends, refutes (\l -> l{lvToppedUp = True})]
                    , [suspends, refutes (\l -> l{lvBornAt = lvBornAt l + 1})]
                    ]
                    $ \moves -> do
                        found <- kindsReleased moves >>= either (fail . show) pure
                        pure [why | (UnclassifiedMove why, _) <- found]
            reasons `shouldSatisfy` (not . any null)
            namesNothingOfTheProgram (map ("reason: " <>) (concat reasons))
        it "leaves a move unclassified when its spend redeemer is not shown" $
            kinds [Move Nothing (Edit id)] `shouldReturn` Right [(UnclassifiedMove "the spend redeemer of the checkpoint is not shown by the provider", NoRedeemer)]
        it "leaves a move unclassified when its action is malformed: wrong fields, a bond option that is neither, a constructor that is no action" $ do
            kinds [Move (Just (PLC.Constr 0 [PLC.I 1])) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "does not have the fields of that action")
            kinds [Move (Just (PLC.Constr 3 [PLC.B "x", PLC.I 0])) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "does not have the fields of that action")
            kinds [Move (Just (PLC.Constr 0 [PLC.I 1, PLC.Constr 7 [], PLC.I 0])) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "bond option")
            kinds [Move (Just (PLC.I 3)) (Edit id)] >>= (`shouldSatisfy` unclassifiedAs "not a constructor")
        it "leaves a move unclassified when the action names another output than the one the checkpoint continues at" $
            kinds [Move (Just (freezeAttestedSpendRedeemerData 0 1)) (Edit (\l -> l{lvFrozen = True}))] >>= (`shouldSatisfy` unclassifiedAs "names output 1 as the successor")
        it "leaves the moves on both sides of a datum that is supplied and is no live checkpoint datum unclassified, not as an absent one" $ do
            kinds [Move (Just (advanceAction Attested 0)) Garbage, advanceTo Attested 2]
                >>= (`shouldSatisfy` allUnclassifiedAs ["the datum after the move", "the datum before the move"])
            kinds [Move (Just (advanceAction Attested 0)) Convicted, advanceTo Attested 2]
                >>= (`shouldSatisfy` allUnclassifiedAs ["convicted checkpoint", "convicted checkpoint"])
        it "reads the action alone, and says so, only for valid actions whose datum is not shown at all" $ do
            kinds [Move (Just (advanceAction Attested 0)) Absent, advanceTo Attested 2] `shouldReturn` Right [(AdvanceMove, RedeemerOnly), (AdvanceMove, RedeemerOnly)]
            kinds [Move (Just (freezeAction Attested 0)) Absent, topsUp] `shouldReturn` Right [(FreezeMove, RedeemerOnly), (TopUpMove, RedeemerOnly)]
        it "refuses a Deposit whose payload does not decode: an element that is no (position, signature) pair is never corroborated" $ do
            let deposit' payload = Move (Just (PLC.Constr 0 [PLC.I 1, PLC.Constr 1 [payload], PLC.I 0])) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1, lvFrozen = False}))
            kinds [deposit' (PLC.List [PLC.I 7])] >>= (`shouldSatisfy` unclassifiedAs "Deposit")
            kinds [deposit' (PLC.List [PLC.List [PLC.I 0]])] >>= (`shouldSatisfy` unclassifiedAs "Deposit")
            kinds [deposit' (PLC.List [PLC.List [PLC.B "x", PLC.B "y"]])] >>= (`shouldSatisfy` unclassifiedAs "Deposit")
            kinds [deposit' (PLC.I 3)] >>= (`shouldSatisfy` unclassifiedAs "Deposit")
        it "refuses, on an attested registry, an Advance and a Freeze that carry no successor index: the form of the abandoned generation is no action of this one" $ do
            kinds [Move (Just (advanceAction Deployed 0)) (Edit (\l -> l{lvSn = lvSn l + 1, lvEpoch = lvEpoch l + 1}))] >>= (`shouldSatisfy` unclassifiedAs "generation")
            kinds [Move (Just (freezeAction Deployed 0)) (Edit (\l -> l{lvFrozen = True}))] >>= (`shouldSatisfy` unclassifiedAs "generation")
        it "never reports a Freeze of a poisoned checkpoint as frozen" $
            kinds [Move (Just (topUpAction 5)) (Edit (\l -> l{lvPoisoned = True, lvToppedUp = True})), freezes Attested]
                >>= (`shouldSatisfy` either (const False) (\ts -> case map fst ts of [_, UnclassifiedMove why] -> "poisoned" `isInfixOf` why; _ -> False))
        it "never labels a Freeze of a supplied poisoned predecessor as a Freeze, whether or not its successor datum is available" $ do
            let poisoned = Move (Just (topUpAction 5)) (Edit (\l -> l{lvPoisoned = True, lvToppedUp = True}))
                closing = advanceTo Attested 9
            kinds [poisoned, Move (Just (freezeAction Attested 0)) Absent, closing]
                >>= (`shouldSatisfy` either (const False) (\ts -> case drop 1 ts of ((UnclassifiedMove why, InvalidEvidence) : _) -> "poisoned" `isInfixOf` why; _ -> False))
            -- the same predecessor with its successor datum shown is still a contradiction, and still not a Freeze
            kinds [poisoned, freezes Attested]
                >>= (`shouldSatisfy` either (const False) (\ts -> case drop 1 ts of [(UnclassifiedMove why, _)] -> "poisoned" `isInfixOf` why; _ -> False))
            -- a clean predecessor with an unavailable successor is the action alone, said so
            kinds [Move (Just (freezeAction Attested 0)) Absent, closing]
                >>= (`shouldSatisfy` either (const False) (\ts -> take 1 ts == [(FreezeMove, RedeemerOnly)]))
        it "reports evidence that was supplied and is invalid as invalid, never as absent: no evidence of absence is claimed" $ do
            kinds [Move (Just (PLC.Constr 3 [PLC.B "x", PLC.I 0])) (Edit id)] >>= (`shouldSatisfy` invalidEvidence)
            kinds [Move (Just (freezeAttestedSpendRedeemerData 0 1)) (Edit (\l -> l{lvFrozen = True}))] >>= (`shouldSatisfy` invalidEvidence)
            kinds [Move (Just (advanceAction Attested 0)) Garbage, advanceTo Attested 2] >>= (`shouldSatisfy` allInvalidEvidence)
            kinds [Move (Just (advanceAction Attested 0)) Convicted, advanceTo Attested 2] >>= (`shouldSatisfy` allInvalidEvidence)
        it "is not linked when the move the provider shows does not spend a checkpoint of the identifier" $ do
            w <- worldOf "case:B empty"
            let stray = mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.fromList [snd (wHolding w)])
                latest = outputAt stray 0
                session = providerOf [latest] (shownBy w [wFold w, historical stray []] [wBooking w, wFold w])
            result <- readOf w session aid
            fmap (fmap (either fst (const AtSignedIdentifier) . readbackLinks)) result `shouldBe` Right (Just AtPendingOutput)
    describe "the signed events that wrote a checkpoint, from the chain" $ do
        it "is the inception of the booking the fold consumed, for a checkpoint the fold made" $ do
            w <- worldOf "case:B empty"
            deployment <- attestedOf w
            written <- writerOf deployment (honest w) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst (wHolding w))
            fmap (map (fmap (qb64Aid . inceptionDigest) . (\bytes -> inceptionFromEvent bytes [] []))) written
                `shouldBe` Right [Right "EIgvoqHwq-DpO8FStujY-u5MDe1JjChiQssTtgBG208B"]
        it "names the missing evidence when the provider shows no producing transaction" $ do
            w <- worldOf "case:B empty"
            deployment <- attestedOf w
            written <- writerOf deployment (providerOf [wHolding w] (shownBy w [] [wBooking w, wFold w])) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst (wHolding w))
            written `shouldSatisfy` either (\case NoProducingTransaction _ -> True; _ -> False) (const False)
        it "is the provider that is down, not a transaction that is missing, when the history of the active token cannot be given" $ do
            w <- worldOf "case:B empty"
            deployment <- attestedOf w
            written <- writerOf deployment (providerOf [wHolding w] (\_ -> Left (HistoryReadFailure (BackendReadFailure "the provider is down")))) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst (wHolding w))
            written `shouldSatisfy` either (\case WriterProviderDown _ -> True; _ -> False) (const False)
        it "is the provider that is down, not a transaction that is missing, when the history of the booking cannot be given" $ do
            w <- worldOf "case:B empty"
            deployment <- attestedOf w
            let shown asset
                    | asset == wApproval w || asset == archiveKey = Left (HistoryReadFailure (BackendReadFailure "the provider is down"))
                    | otherwise = shownBy w [wFold w] [] asset
            written <- writerOf deployment (providerOf [wHolding w] shown) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst (wHolding w))
            written `shouldSatisfy` either (\case WriterProviderDown _ -> True; _ -> False) (const False)
        it "names the missing evidence when an advance does not carry the signed bytes of its rotation" $ do
            (w, shown, latest) <- movedWorld [advanceTo Attested 1]
            deployment <- attestedOf w
            written <- writerOf deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst latest)
            written `shouldSatisfy` either (\case WriterEvidenceAbsent _ -> True; _ -> False) (const False)
        it "walks through a Freeze, which keeps the key state and carries no event" $ do
            (w, shown, latest) <- movedWorld [freezes Attested]
            deployment <- attestedOf w
            written <- writerOf deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst latest)
            fmap length written `shouldBe` Right 1
        it "stops at a move it cannot classify, which cannot be said to carry no event" $ do
            (w, shown, latest) <- movedWorld [Move Nothing (Edit id)]
            deployment <- attestedOf w
            written <- writerOf deployment (providerOf [latest] (shownBy w (wFold w : shown) [wBooking w, wFold w])) "BKCapfR6Z1mAL_lV-NwtKhSlyZ0jvpf4ZBJ_-Tg0VaTw" (fst latest)
            -- the walk stopped before it looked for bytes: it says so, and nothing of their absence
            either renderWriterMissing (const "written") written
                `shouldSatisfy` ("the history from the registration to the live checkpoint cannot be followed: " `isPrefixOf`)
    describe "a transaction in a later block of the history is found" $
        it "links the booking when the provider streams it after other transactions of the approval" $ do
            w <- worldOf "reference:I01"
            result <-
                readOf
                    w
                    (providerOf [wHolding w] (shownBy w [wFold w] [wFold w, wFold w, wBooking w]))
                    "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            case result of
                Right (Just rb) -> fmap linkedBooking (readbackLinks rb) `shouldBe` Right (historicalId (wBooking w))
                other -> fail ("a checkpoint was expected: " <> show (fmap (fmap readbackIdentifier) other))
    describe "a link the provider cannot show leaves the stored state, marked not linked, and no digest" $ do
        let unlinked name provider expected = it name $ do
                w <- worldOf "reference:I01"
                result <- readOf w (provider w) "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
                case result of
                    Right (Just rb) -> do
                        readbackIdentifier rb `shouldBe` "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
                        readbackKeys rb `shouldBe` ["DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"]
                        expected (readbackLinks rb)
                    other -> fail ("stored state was expected: " <> show (fmap (fmap readbackIdentifier) other))
            failedAt link failure = \case
                Left (l, f) -> (l, f) `shouldBe` (link, failure)
                Right _ -> fail "the links must not be complete"
        unlinked
            "the fold transaction is not among the transactions shown for the active token"
            (\w -> providerOf [wHolding w] (shownBy w [] [wBooking w, wFold w]))
            (failedAt AtFoldTransaction (NotShown AtFoldTransaction))
        unlinked
            "the fold shows no request of the identifier among its spent outputs"
            ( \w ->
                providerOf
                    [wHolding w]
                    (shownBy w [(wFold w){spentOutputs = []}] [wBooking w, wFold w])
            )
            (failedAt AtPendingOutput (NotShown AtPendingOutput))
        unlinked
            "the archive of the provider does not hold the booking transaction: the read is refused and names the transaction"
            (\w -> providerOf [wHolding w] (shownBy w [wFold w] [wFold w]))
            ( \case
                Left (AtBookingTransaction, ProviderRefused AtBookingTransaction said) -> said `shouldSatisfy` (\text -> "does not hold the transaction" `isInfixOf` text)
                other -> fail ("a refusal naming the booking transaction was expected: " <> show other)
            )
        unlinked
            "the booking transaction carries no evidence at the index of the request"
            ( \w ->
                providerOf
                    [wHolding w]
                    (shownBy w [wFold w] [(wBooking w){historicalTx = historicalTx (wFold w)}, wFold w])
            )
            (failedAt AtBookingEvidence (NotShown AtBookingEvidence))
        unlinked
            "the provider refuses the history of the approval"
            ( \w ->
                providerOf [wHolding w] $ \asset ->
                    if asset == wApproval w || asset == archiveKey
                        then Left (HistoryReadFailure (BackendReadFailure "history is not served"))
                        else shownBy w [wFold w] [] asset
            )
            ( \case
                Left (AtBookingTransaction, ProviderUnreachable AtBookingTransaction _) -> pure ()
                other -> fail ("an unreachable provider was expected for the history of the approval: " <> show other)
            )
    describe "the evidence is not one complete inception" $ do
        it "names the evidence of the booking, not the signed identifier, and supplies no digest" $ do
            w <- worldOf "reference:I01"
            let garbled = (wBooking w){historicalTx = garble (historicalTx (wBooking w))}
            result <-
                readOf
                    w
                    (providerOf [wHolding w] (shownBy w [wFold w] [garbled, wFold w]))
                    "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            case result of
                Right (Just rb) -> readbackLinks rb `shouldBe` Left (AtBookingEvidence, EvidenceUndecodable)
                other -> fail ("stored state was expected: " <> show (fmap (fmap readbackIdentifier) other))
        it "is the same result for bytes that are cut short" $
            signedDigest "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ" "{\"v\":\"KERI10JSON" `shouldBe` Left EvidenceUndecodable
    describe "the evidence is for the identifier that is stored" $
        it "the signed identifier of the evidence differs from the stored one" $ do
            w <- worldOf "reference:I01"
            other <- worldOf "reference:I02"
            let swapped = (wBooking w){historicalTx = historicalTx (wBooking other)}
            result <-
                readOf
                    w
                    (providerOf [wHolding w] (shownBy w [wFold w] [swapped, wFold w]))
                    "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            case result of
                Right (Just rb) -> readbackLinks rb `shouldBe` Left (AtSignedIdentifier, IdentifierDiffers)
                other' -> fail ("stored state was expected: " <> show (fmap (fmap readbackIdentifier) other'))
    describe "the digest of the signed bytes" $ do
        it "is recomputed from them, and the digest they carry must be the one they bind" $ do
            refs <- loadReferences
            let r = pick "I01" refs
                said = TE.encodeUtf8 (refSaid r)
                changed = BS.take 2 said <> (if BS.index said 2 == 0x41 then "B" else "A") <> BS.drop 3 said
            fmap qb64Aid (signedDigest (TE.encodeUtf8 (refIdentifier r)) (refEvent r)) `shouldBe` Right said
            signedDigest (TE.encodeUtf8 (refIdentifier r)) (respell (refEvent r) said changed)
                `shouldBe` Left DigestDoesNotBind
        it "is not supplied when the identifier of the bytes is another" $ do
            refs <- loadReferences
            signedDigest (TE.encodeUtf8 (refIdentifier (pick "I02" refs))) (refEvent (pick "I01" refs))
                `shouldBe` Left IdentifierDiffers
    describe "an identifier nothing holds" $
        it "is read as nothing, not as an error" $ do
            w <- worldOf "reference:I01"
            result <- readOf w (providerOf [] (shownBy w [] [])) "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"
            fmap (fmap readbackIdentifier) result `shouldBe` Right Nothing

-- | The same transaction with the signed bytes of every Issue entry replaced by bytes that are no event.
garble :: ConwayTx -> ConwayTx
garble tx = tx & witsTxL . rdmrsTxWitsL %~ (\(Redeemers m) -> Redeemers (Map.map (\(Data d, units) -> (Data (issue d), units)) m))
  where
    issue = \case
        PLC.Constr 0 [application, PLC.List entries] -> PLC.Constr 0 [application, PLC.List (map entry entries)]
        other -> other
    entry = \case
        PLC.Constr 0 [index, PLC.Constr 0 (PLC.B _ : rest)] -> PLC.Constr 0 [index, PLC.Constr 0 (PLC.B "not an event" : rest)]
        other -> other

-- | A move of the checkpoint: the spend redeemer it carries (none: no redeemer) and the datum it leaves.
data Move = Move (Maybe PLC.Data) Leaves

-- | The datum a move leaves: the spent datum edited, the spent record rewritten, none shown, not a checkpoint datum, a convicted checkpoint's datum.
data Leaves = Edit (CheckpointDatumV2 -> CheckpointDatumV2) | Rewrite (RecordedDatum -> RecordedDatum) | Absent | Garbage | Convicted

{- | The actions as the validator's wire carries them.
| The generation of the deployment an action is written for: the attested one carries the successor index, the deployed one does not.
-}
data Form = Attested | Deployed

-- | The actions as the validator's wire of each generation carries them.
advanceAction, advanceDepositAction, freezeAction :: Form -> Integer -> PLC.Data
advanceAction Attested = advanceAttestedSpendRedeemerData 1 Keep
advanceAction Deployed = \_ -> advanceSpendRedeemerData 1 Keep
advanceDepositAction Attested = advanceAttestedSpendRedeemerData 1 (Deposit [(0, BS.replicate 64 7)])
advanceDepositAction Deployed = \_ -> advanceSpendRedeemerData 1 (Deposit [(0, BS.replicate 64 7)])
freezeAction Attested = freezeAttestedSpendRedeemerData 1
freezeAction Deployed = \_ -> freezeSpendRedeemerData 1

topUpAction :: Integer -> PLC.Data
topUpAction = topUpSpendRedeemerData

-- | The same record with its live facts edited.
withFacts :: RecordedDatum -> (CheckpointDatumV2 -> CheckpointDatumV2) -> RecordedDatum
withFacts record edit = case record of
    NoRecordDatum l -> NoRecordDatum (edit l)
    CheckpointClaimedDatum l c -> CheckpointClaimedDatum (edit l) c
    CheckpointSuspendedDatum l r -> CheckpointSuspendedDatum (edit l) r

-- | The record with the top-up mark set and nothing else changed.
markedRecord :: RecordedDatum -> RecordedDatum
markedRecord record = withFacts record (\l -> l{lvToppedUp = True})

-- | A top-up of any record: the mark, nothing else.
marksRecord :: Leaves
marksRecord = Rewrite markedRecord

-- | A Suspend: the same facts under a claim of the sequence two later.
suspends :: Move
suspends =
    Move
        (Just (suspendSpendRedeemerData 0))
        (Rewrite (\r -> CheckpointClaimedDatum (recordedLive r) (SuspensionClaim (BS.replicate 29 1) (lvSn (recordedLive r) + 2) (BS.replicate 32 9) 1_000 22_000_000)))

-- | A Settle: the same facts, suspended on the claimed rotation.
settles :: Move
settles =
    Move
        (Just (settleSpendRedeemerData 1 0))
        (Rewrite (\case CheckpointClaimedDatum l c -> CheckpointSuspendedDatum l (RecordedRotation (scSn c) (scDigest c)); other -> other))

-- | An Advance that refutes a claim or lifts a suspension: the facts rotated by some sequences, ordinary again.
resolvesBy :: Integer -> Move
resolvesBy delta =
    Move (Just (advanceAction Attested 0)) (Rewrite (rotatedBy delta))

-- | A RefuteEarlier: the same, under the action of that arm.
refutesEarlierBy :: Integer -> Move
refutesEarlierBy delta =
    Move (Just (refuteEarlierSpendRedeemerData 1 0)) (Rewrite (rotatedBy delta))

rotatedBy :: Integer -> RecordedDatum -> RecordedDatum
rotatedBy delta r =
    let l = recordedLive r in NoRecordDatum l{lvSn = lvSn l + delta, lvEpoch = lvEpoch l + 1, lvToppedUp = False}

-- | An Advance to a native sequence: one more epoch, nothing marked.
advanceTo :: Form -> Integer -> Move
advanceTo form sn =
    Move (Just (advanceAction form 0)) (Edit (\l -> l{lvSn = sn, lvEpoch = lvEpoch l + 1, lvPoisoned = False, lvToppedUp = False}))

-- | An Advance under Deposit: the checkpoint is unfrozen.
advanceDepositing :: Form -> Integer -> Move
advanceDepositing form sn =
    Move (Just (advanceDepositAction form 0)) (Edit (\l -> l{lvSn = sn, lvEpoch = lvEpoch l + 1, lvFrozen = False, lvToppedUp = False}))

-- | A Freeze: the frozen flag, nothing else.
freezes :: Form -> Move
freezes form = Move (Just (freezeAction form 0)) (Edit (\l -> l{lvFrozen = True}))

-- | A TopUp: the mark, nothing else.
topsUp :: Move
topsUp = Move (Just (topUpAction 5)) (Edit (\l -> l{lvToppedUp = True}))

-- | The world of a folded identifier, and the transactions of the moves made of its checkpoint, one after the other.
movedWorld :: [Move] -> IO (World, [HistoricalTransaction], (TxIn, TxOut ConwayEra))
movedWorld moves = do
    w <- worldOf "case:B empty"
    let baseLive = case inlineDatumOf (snd (wHolding w)) >>= checkpointDatumFromData of
            Just (V2 live@CheckpointLive{}) -> live
            _ -> error "the fold leaves a live datum"
        step (acc, spent) move =
            let tx = movedTx baseLive move spent
             in (acc <> [historical tx [spent]], outputAt tx 0)
        (shown, latest) = foldl step ([], wHolding w) moves
    pure (w, shown, latest)

{- | The transaction of a move: it spends the checkpoint output and leaves the datum the move gives, at its first
output, under the redeemer of the action.
-}
movedTx :: CheckpointDatumV2 -> Move -> (TxIn, TxOut ConwayEra) -> ConwayTx
movedTx base (Move action leaves) (ref, out) =
    mkBasicTx (mkBasicTxBody & inputsTxBodyL .~ Set.singleton ref & outputsTxBodyL .~ StrictSeq.fromList [moved])
        & witsTxL . rdmrsTxWitsL .~ Redeemers (maybe Map.empty (\a -> Map.singleton (ConwaySpending (AsIx 0)) (Data a, ExUnits 0 0)) action)
  where
    moved = case (leaves, inlineDatumOf out >>= checkpointDatumFromData) of
        (Rewrite change, _) -> out & datumTxOutL .~ mkInlineDatum (recordedDatumToData (change (fromMaybe (NoRecordDatum base) (inlineDatumOf out >>= recordedDatumFromData))))
        (Edit change, Just (V2 live@CheckpointLive{})) -> out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (change live)))
        (Edit change, _) -> out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (change base)))
        (Absent, _) -> out & datumTxOutL .~ NoDatum
        (Garbage, _) -> out & datumTxOutL .~ mkInlineDatum (PLC.I 5)
        (Convicted, _) -> out & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 (CheckpointConvicted "x" 0 0)))

transitionsOf :: Either ReadFailure (Maybe Readback) -> Either String [(TransitionKind, TransitionEvidence)]
transitionsOf = \case
    Right (Just rb) -> case readbackLinks rb of
        Right linked -> Right [(transitionKind t, transitionEvidence t) | t <- linkedTransitions linked]
        Left failure -> Left (show failure)
    other -> Left (show (fmap (fmap readbackIdentifier) other))

{- | The deployment of the world's registry as the attested generation has it: with the fact and change policies, so the
spend actions of its checkpoints are the attested forms.
-}
attestedOf :: World -> IO RegistryDeployment
attestedOf = attestedFrom "KERI_ATTESTED_BLUEPRINT"

-- | The same as the blueprint of release 0.15.0 has it: with its policies and its rule of refutation.
releasedOf :: World -> IO RegistryDeployment
releasedOf = attestedFrom "KERI_RELEASED_BLUEPRINT"

-- | The attested deployment of the world's registry by the blueprint the environment variable names.
attestedFrom :: String -> World -> IO RegistryDeployment
attestedFrom variable w = do
    blueprint <- getEnv variable >>= loadBlueprint >>= either fail pure
    let registry = scRegistry (wScenario w)
    attested <- either fail pure (deriveAttestedRegistryScripts (deploymentTerms registry) (OutputReference (BS.replicate 32 0x77) 3) blueprint)
    rule <- either fail pure (refutationRule blueprint)
    pure registry{deploymentPolicies = Just (attestedPolicies attested), deploymentRefutation = rule}
