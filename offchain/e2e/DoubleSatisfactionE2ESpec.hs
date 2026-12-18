{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : DoubleSatisfactionE2ESpec
Description : Devnet test of conviction-refund double satisfaction (Variants A and B)

Variant A — conviction + expired request return in one transaction for the same
refund address:
* @checkpoint_register.ak:551-573@ (@refund_paid@) requires some output (other
  than the convictor's) paying the refund address at least @bond_held + pool@;
* @application/spend.ak:286-325@ (@money_routed@) requires outputs at the
  request's refund address to sum to at least @request_lovelace - minimum_tip@.
Tests one output paying @max(convict_owed, return_owed)@, plus controls:
full sum accepted and read back; below @return_owed@ refused by
@keri_application@; below @convict_owed@ refused by both; split outputs summing
above @return_owed@ with each output below @convict_owed@ refused by
@checkpoint_register@ alone.

Variant B — two convictions in one transaction for the same refund address:
Registers and folds two distinct live checkpoints in the same registry sharing
the dedicated refund address, then attempts to spend both with @Convict@
redeemers in one transaction (both with shared @convictor_output_index@ and
@max(C1, C2)@ refund, and with separate convictor payouts and full @C1 + C2@
refund). Tests whether the single-withdrawal observer binding
(@checkpoint_register.ak:277-297@, @claim.own_ref == Some(own_ref)@) refuses
the second checkpoint spend on the node.
-}
module DoubleSatisfactionE2ESpec (spec) where

import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    RegistrationData (..),
    SpendAction (..),
    spendActionData,
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    convictedOf,
 )
import Cardano.KERI.AID.Checkpoint.Entitlement (EntitledEnforcementPlan)
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda, withValue)
import Cardano.KERI.AID.Checkpoint.Wire (asPlcData, convictSpendRedeemerData)
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex, tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    ValidityPlan (..),
    plutusAddressOf,
 )
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
    referenceInputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (datsTxWitsL, rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), TxIx (..))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (bodyTxL)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId, TxIn (..))
import Cardano.Node.Client.E2E.Setup (keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Tx.Balance (computeScriptIntegrity)
import Control.Concurrent (threadDelay)
import Control.Monad (unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Foldable (toList)
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Registry.Library (awaitChainTime)
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data (Data (..))
import System.IO (hFlush, hPutStrLn, stderr)
import Test.Hspec

type Purpose = ConwayPlutusPurpose AsIx ConwayEra

-- | Semantic script role in a Variant A combined transaction, stable across fresh reservations.
data ScriptRole
    = RoleCheckpointSpend
    | RoleRequestSpend
    | RoleReservationSpend
    | RoleCommitmentMint
    | RoleApplicationMint
    | RoleReward !Purpose
    deriving stock (Eq, Ord, Show)

-- | Semantic script role in a Variant B two-conviction transaction, stable across fresh reservations.
data VariantBRole
    = RoleBCheckpoint1Spend
    | RoleBCheckpoint2Spend
    | RoleBReservationSpend
    | RoleBCommitmentMint
    | RoleBReward !Purpose
    deriving stock (Eq, Ord, Show)

spec :: Spec
spec =
    describe "double-satisfaction: conviction refund" $ do
        around stagedCheckpointDevnet $
            it "variant A: evaluates controls and tests max(owed) for conviction + request return" $
                doubleSatisfactionAndControlsJourney
        around stagedCheckpointDevnet $
            it "variant A positive control: accepts and reads back the full sum for conviction + request return" $
                fullSumControlJourney
        around stagedCheckpointDevnet $
            it "variant B: tests two convictions in one transaction on the same registry" $
                variantBTwoConvictionsJourney

{- | A dedicated testnet key address used strictly as the refund address for
both the registered checkpoint(s) and the expired registration request. It is
distinct from 'envOwner' (the payer/change address) and from 'storyConvictor',
so the only output(s) sent to it in the combined transaction are the refund
output(s) under test.
-}
dedicatedRefundAddress :: Addr
dedicatedRefundAddress =
    Addr
        Testnet
        (KeyHashObj (keyHashFromSignKey (mkSignKey (BS.replicate 32 0x79))))
        StakeRefNull

extraCombinedFee :: Integer
extraCombinedFee = 1_000_000

say :: String -> IO ()
say line = hPutStrLn stderr ("DSAT " <> line) >> hFlush stderr

-- ---------------------------------------------------------------------------
-- Variant A: conviction + expired request return
-- ---------------------------------------------------------------------------

data CombinedSetup = CombinedSetup
    { csEnv :: !CheckpointEnv
    , csCheckpointRef :: !(TxIn, TxOut ConwayEra)
    , csEnforcementRef :: !(TxIn, TxOut ConwayEra)
    , csApplicationRef :: !(TxIn, TxOut ConwayEra)
    , csConfigurationRef :: !(TxIn, TxOut ConwayEra)
    , csActive :: !CheckpointInput
    , csExpiredBooking :: !Booking
    , csConvictor :: !ByteString
    , csFixture :: !ConvictStoryFixture
    , csConvictOwed :: !Integer
    , csReturnOwed :: !Integer
    , csRequestCoin :: !Integer
    }

{- | Reach a state where a live checkpoint and an expired registration request
share 'dedicatedRefundAddress', using only legitimate protocol transactions:
1. Book a second AID ('honest_2key') naming 'dedicatedRefundAddress' and leave it unfolded.
2. Register, fold, and advance the convict-story AID ('freeze_story') naming
   'dedicatedRefundAddress'.
3. Wait until the chain passes the second booking's 'process_deadline'.
-}
setupCombinedState :: CheckpointEnv -> IO CombinedSetup
setupCombinedState baseEnv = do
    let env = baseEnv{envRefund = dedicatedRefundAddress}
    unless (envRefund env /= envOwner env) $
        fail "dsat: dedicated refund address must differ from payer address"
    fixture <- loadConvictStoryFixture
    (otherAid, _) <- loadLifecycleFixture
    references <- deployRegisterReferences env
    checkpointRef <-
        requireJust "dsat: checkpoint_register reference is absent" (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <-
        requireJust "dsat: observer_enforcement reference is absent" (envEnforcementReference env)
    applicationRef <- applicationReferenceOf env
    configurationRef <- configurationOf env
    -- Book the second identity first so its 90 s process window ticks while the
    -- checkpoint registers and advances twice.
    expiredBooking <- bookRegistration env otherAid
    active <-
        prepareConvictActive
            env
            references
            checkpointRef
            advanceRef
            "DSAT"
            fixture
    let deadline = requestProcessDeadline (bookingRecord expiredBooking)
    awaitChainTime env "dsat: expired request deadline" deadline
    -- Verify both on-chain records carry the exact same dedicated refund address.
    let facts = checkpointFacts active
        checkpointCoin = unCoin (snd (checkpointUtxo active) ^. coinTxOutL)
        expectedRefundBytes = serialiseAddr (envRefund env)
    (bondHeld, pool) <- case facts of
        Live{lvFrozen, lvRefundTo} -> do
            unless (lvRefundTo == expectedRefundBytes) $
                fail "dsat: live checkpoint refund_to does not match dedicated refund address"
            poolVal <-
                requireJust "dsat: checkpoint holds less than its floor" $
                    withValue checkpointMinAda registrationBond freezeBond facts checkpointCoin
            pure (if lvFrozen then 0 else freezeBond, poolVal)
        TerminationPending{} -> fail "dsat: checkpoint is not live"
    unless (requestRefundAddress (bookingRecord expiredBooking) == plutusAddressOf (envRefund env)) $
        fail "dsat: expired request refund_address does not match dedicated refund address"
    let convictOwed = bondHeld + pool
        requestCoin = unCoin (snd (bookingOutput expiredBooking) ^. coinTxOutL)
        tip = minimumTip (registryParameters (envTerms env))
        returnOwed = max 0 (requestCoin - tip)
    unless (convictOwed == checkpointCoin - checkpointMinAda - registrationBond) $
        fail "dsat: convictOwed formula mismatch"
    unless (convictOwed > 0 && returnOwed > 0 && convictOwed /= returnOwed) $
        fail
            ( "dsat: expected distinct positive owed amounts, got convict="
                <> show convictOwed
                <> " return="
                <> show returnOwed
            )
    say
        ( "VARIANT=A SETUP refund_addr="
            <> show (envRefund env)
            <> " refund_bytes="
            <> hexOf expectedRefundBytes
            <> " checkpoint_in="
            <> show (fst (checkpointUtxo active))
            <> " checkpoint_coin="
            <> show checkpointCoin
            <> " bond_held="
            <> show bondHeld
            <> " pool="
            <> show pool
            <> " convict_owed="
            <> show convictOwed
            <> " request_in="
            <> show (fst (bookingOutput expiredBooking))
            <> " request_coin="
            <> show requestCoin
            <> " minimum_tip="
            <> show tip
            <> " return_owed="
            <> show returnOwed
            <> " sum_owed="
            <> show (convictOwed + returnOwed)
            <> " max_owed="
            <> show (max convictOwed returnOwed)
        )
    pure
        CombinedSetup
            { csEnv = env
            , csCheckpointRef = checkpointRef
            , csEnforcementRef = enforcementRef
            , csApplicationRef = applicationRef
            , csConfigurationRef = configurationRef
            , csActive = active
            , csExpiredBooking = expiredBooking
            , csConvictor = beneficiaryPkh storyConvictor
            , csFixture = fixture
            , csConvictOwed = convictOwed
            , csReturnOwed = returnOwed
            , csRequestCoin = requestCoin
            }

-- | Classify a Plutus purpose in a Variant A combined transaction into its semantic 'ScriptRole'.
classifyPurpose :: CombinedSetup -> ConwayTx -> Purpose -> ScriptRole
classifyPurpose setup tx = \case
    ConwaySpending (AsIx i) ->
        let inputs = tx ^. bodyTxL . inputsTxBodyL
            txIn = Set.elemAt (fromIntegral i) inputs
         in if txIn == fst (checkpointUtxo (csActive setup))
                then RoleCheckpointSpend
                else
                    if txIn == fst (bookingOutput (csExpiredBooking setup))
                        then RoleRequestSpend
                        else RoleReservationSpend
    ConwayMinting (AsIx i) ->
        let MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
            policy = fst (Map.elemAt (fromIntegral i) minted)
         in if policy == applicationPolicy (csEnv setup)
                then RoleApplicationMint
                else RoleCommitmentMint
    other -> RoleReward other

-- | Convert a purpose-keyed budget map into a role-keyed budget map.
toRoleBudgets :: CombinedSetup -> ConwayTx -> Map.Map Purpose ExUnits -> Map.Map ScriptRole ExUnits
toRoleBudgets setup tx = Map.mapKeys (classifyPurpose setup tx)

{- | Hook that merges the expired request return into a conviction transaction
and replaces the checkpoint's single refund output with @refundAmounts@ paid to
@envRefund@. Preserves exact lovelace and asset conservation and renumbers all
spending and minting redeemers cleanly.
-}
combineConvictAndReturnHook ::
    CombinedSetup ->
    [Integer] ->
    Maybe (Map.Map ScriptRole ExUnits) ->
    ConvictHook
combineConvictAndReturnHook setup refundAmounts fixedRoleBudgets validity plain = do
    let env = csEnv setup
        booking = csExpiredBooking setup
        deadline = requestProcessDeadline (bookingRecord booking)
    unless (lowerPosixMs validity >= deadline) $
        fail
            ( "dsat: combined validity lower bound "
                <> show (lowerPosixMs validity)
                <> " precedes request deadline "
                <> show deadline
            )
    params <-
        withinSecs 30 "dsat: query protocol parameters" $
            queryProtocolParams (envProvider env)
    pure $ \passedBudgets -> do
        (tx, expected) <- plain Map.empty
        let body = tx ^. bodyTxL
            inputs = body ^. inputsTxBodyL
            requestIn = fst (bookingOutput booking)
            inputs' = Set.insert requestIn inputs
            refInputs' =
                Set.union
                    (Set.fromList [fst (csApplicationRef setup), fst (csConfigurationRef setup)])
                    (body ^. referenceInputsTxBodyL)
            approvalBurn =
                tokenValue
                    (applicationPolicy env)
                    (Tx.approval (bookingRecord booking))
                    (-1)
            mint = body ^. mintTxBodyL
            mint' = mint <> approvalBurn
            MultiAsset minted = mint
            MultiAsset minted' = mint'
            forward = \case
                ConwayMinting (AsIx i) ->
                    ConwayMinting
                        ( AsIx
                            ( fromIntegral
                                (Map.findIndex (fst (Map.elemAt (fromIntegral i) minted)) minted')
                            )
                        )
                ConwaySpending (AsIx i) ->
                    ConwaySpending
                        ( AsIx
                            ( fromIntegral
                                (Set.findIndex (Set.elemAt (fromIntegral i) inputs) inputs')
                            )
                        )
                other -> other
            requestSpendPurpose =
                ConwaySpending (AsIx (spendingIndex requestIn inputs'))
            appMintPurpose =
                ConwayMinting (AsIx (mintingIndex (applicationPolicy env) mint'))
            roleOf = \case
                ConwaySpending (AsIx i) ->
                    let txIn = Set.elemAt (fromIntegral i) inputs'
                     in if txIn == fst (checkpointUtxo (csActive setup))
                            then RoleCheckpointSpend
                            else
                                if txIn == requestIn
                                    then RoleRequestSpend
                                    else RoleReservationSpend
                ConwayMinting (AsIx i) ->
                    let policy = fst (Map.elemAt (fromIntegral i) minted')
                     in if policy == applicationPolicy env
                            then RoleApplicationMint
                            else RoleCommitmentMint
                other -> RoleReward other
        outputs <- case toList (body ^. outputsTxBodyL) of
            [o0, o1, o2, o3, o4] -> do
                unless (o3 ^. addrTxOutL == envRefund env) $
                    fail "dsat: expected conviction refund at output index 3"
                unless (unCoin (o3 ^. coinTxOutL) == csConvictOwed setup) $
                    fail "dsat: conviction refund output does not equal convict_owed"
                unless (o4 ^. addrTxOutL == envOwner env) $
                    fail "dsat: expected payer change at output index 4"
                unless
                    ( all
                        ((/= envRefund env) . (^. addrTxOutL))
                        [o0, o1, o2, o4]
                    )
                    $ fail "dsat: another output pays the dedicated refund address"
                let totalPaid = sum refundAmounts
                    refundOuts =
                        [ mkBasicTxOut (envRefund env) (inject (Coin amt))
                        | amt <- refundAmounts
                        ]
                    changeDelta =
                        csConvictOwed setup
                            + csRequestCoin setup
                            - totalPaid
                            - extraCombinedFee
                    o4' = o4 & valueTxOutL %~ addLovelace changeDelta
                pure (StrictSeq.fromList ([o0, o1, o2] <> refundOuts <> [o4']))
            other ->
                fail ("dsat: expected 5 conviction outputs, got " <> show (length other))
        let Coin baseFee = body ^. feeTxBodyL
            Redeemers baseRedeemers = tx ^. witsTxL . rdmrsTxWitsL
            shifted = Map.mapKeys forward baseRedeemers
            defaultReturnUnits = ExUnits 2_000_000 1_000_000_000
            withReturn =
                Map.insert
                    appMintPurpose
                    (ledgerData (List []), defaultReturnUnits)
                    ( Map.insert
                        requestSpendPurpose
                        (ledgerData (spendActionData ReturnRegistration), defaultReturnUnits)
                        shifted
                    )
            appliedRedeemers =
                Redeemers $
                    Map.mapWithKey
                        ( \purpose (rdmrData, defUnits) ->
                            let chosen = case fixedRoleBudgets of
                                    Just roleMap -> Map.findWithDefault defUnits (roleOf purpose) roleMap
                                    Nothing -> Map.findWithDefault defUnits purpose passedBudgets
                             in (rdmrData, chosen)
                        )
                        withReturn
            integrity =
                computeScriptIntegrity
                    (Set.singleton PlutusV3)
                    params
                    appliedRedeemers
                    (tx ^. witsTxL . datsTxWitsL)
            edited =
                tx
                    & bodyTxL . inputsTxBodyL .~ inputs'
                    & bodyTxL . referenceInputsTxBodyL .~ refInputs'
                    & bodyTxL . outputsTxBodyL .~ outputs
                    & bodyTxL . mintTxBodyL .~ mint'
                    & bodyTxL . feeTxBodyL .~ Coin (baseFee + extraCombinedFee)
                    & bodyTxL . scriptIntegrityHashTxBodyL .~ integrity
                    & witsTxL . rdmrsTxWitsL .~ appliedRedeemers
            expected' =
                Set.insert
                    appMintPurpose
                    (Set.insert requestSpendPurpose (Set.map forward expected))
        pure (edited, expected')

-- | Open a fresh conviction reservation for one Variant A case.
openFreshPlan :: CombinedSetup -> String -> IO EntitledEnforcementPlan
openFreshPlan setup nonceLabel =
    prepareLiveEntitlement
        (csEnv setup)
        (csActive setup)
        (fsConflictEvidence (csFixture setup))
        (csConvictor setup)
        (commitmentNonce nonceLabel)

-- | Read back every output of an accepted Variant A combined transaction and verify inputs spent.
readBackCombinedTx ::
    CombinedSetup ->
    String ->
    TxId ->
    Integer ->
    IO ()
readBackCombinedTx setup label txId expectedRefundPaid = do
    let env = csEnv setup
        prov = envProvider env
        refs = [TxIn txId (TxIx i) | i <- [0 .. 4]]
        pollAll :: Int -> IO (Map.Map TxIn (TxOut ConwayEra))
        pollAll remaining = do
            found <- withinSecs 30 (label <> ": read back outputs") $ queryUTxOByTxIn prov (Set.fromList refs)
            if Map.size found == 5
                then pure found
                else do
                    when (remaining <= 0) $
                        fail (label <> ": outputs did not settle on chain; found " <> show (Map.keys found))
                    threadDelay 1_000_000
                    pollAll (remaining - 1)
    settled <- pollAll 90
    let outputAt i =
            requireJust
                (label <> ": missing settled output " <> show i)
                (Map.lookup (TxIn txId (TxIx i)) settled)
    out0 <- outputAt 0
    out1 <- outputAt 1
    out2 <- outputAt 2
    out3 <- outputAt 3
    out4 <- outputAt 4
    let aidName = checkpointToken env (checkpointDatum (csActive setup))
    unless (unCoin (out1 ^. coinTxOutL) == registrationBond) $
        fail (label <> ": convictor output coin mismatch")
    unless
        ( out2 ^. addrTxOutL == roleAddress env Active
            && hasAsset (statePolicyId env) aidName out2
            && unCoin (out2 ^. coinTxOutL) == checkpointMinAda
        )
        $ fail (label <> ": pending termination output mismatch")
    case extractDatum out2 of
        Just (V2 TerminationPending{}) -> pure ()
        other -> fail (label <> ": pending output datum is not TerminationPending: " <> show other)
    unless
        ( out3 ^. addrTxOutL == envRefund env
            && unCoin (out3 ^. coinTxOutL) == expectedRefundPaid
            && let MaryValue _ ma = out3 ^. valueTxOutL in ma == mempty
        )
        $ fail
            ( label
                <> ": refund output mismatch: got addr="
                <> show (out3 ^. addrTxOutL)
                <> " coin="
                <> show (unCoin (out3 ^. coinTxOutL))
            )
    -- Confirm both protocol inputs (checkpoint and registration request) are spent.
    remainingInputs <-
        withinSecs 30 (label <> ": check inputs spent") $
            queryUTxOByTxIn
                prov
                (Set.fromList [fst (checkpointUtxo (csActive setup)), fst (bookingOutput (csExpiredBooking setup))])
    unless (Map.null remainingInputs) $
        fail (label <> ": expected checkpoint and request inputs to be spent, still present: " <> show (Map.keys remainingInputs))
    say
        ( "VARIANT=A READBACK case="
            <> label
            <> " txId="
            <> show txId
            <> " out0_commitment_refund="
            <> show (unCoin (out0 ^. coinTxOutL))
            <> " out1_convictor="
            <> show (unCoin (out1 ^. coinTxOutL))
            <> " out2_pending_termination="
            <> show (unCoin (out2 ^. coinTxOutL))
            <> " out3_refund_addr="
            <> show (out3 ^. addrTxOutL)
            <> " out3_refund_coin="
            <> show (unCoin (out3 ^. coinTxOutL))
            <> " out4_change_coin="
            <> show (unCoin (out4 ^. coinTxOutL))
            <> " inputs_spent=True"
        )

-- | Assert that a node rejection is a Phase-2 script failure and not an unrelated Phase-1/budget/fee/clock error.
assertScriptRefusal :: String -> String -> IO ()
assertScriptRefusal label reason = do
    let forbidden =
            [ "OutsideValidityIntervalUTxO"
            , "FeeTooSmallUTxO"
            , "ExUnitsTooBigUTxO"
            , "MissingVKeyWitnessesUTxO"
            , "InsufficientCollateral"
            , "CollateralContainsNonADA"
            , "ValueNotConservedUTxO"
            , "BadInputsUTxO"
            ]
    mapM_
        ( \needle ->
            when (needle `isInfixOf` reason) $
                fail (label <> ": refused for unrelated reason (" <> needle <> "): " <> reason)
        )
        forbidden
    unless ("ValidationTagMismatch" `isInfixOf` reason || "FailedUnexpectedly" `isInfixOf` reason) $
        fail (label <> ": refusal is not a Phase-2 script failure: " <> reason)

{- | Run a Variant A negative control: evaluate per-script outcomes, verify
exact failing role set, rebuild with role-keyed passing budgets within
@ppMaxTxExUnits@, submit to the node, and assert a Phase-2 script refusal.
-}
runRefusedControl ::
    CombinedSetup ->
    String ->
    String ->
    [Integer] ->
    Map.Map ScriptRole ExUnits ->
    Set.Set ScriptRole ->
    IO ()
runRefusedControl setup label nonceLabel refundAmounts baseRoleBudgets expectedFailRoles = do
    let env = csEnv setup
    plan <- openFreshPlan setup nonceLabel
    (candidate, expected, observed) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup refundAmounts (Just baseRoleBudgets))
            env
            label
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            plan
    unless (Map.keysSet observed == expected) $
        fail (label <> ": unexpected purpose set: " <> show (Map.keysSet observed))
    let roleObserved = Map.mapKeys (classifyPurpose setup candidate) observed
        actualFailRoles = Set.fromList [r | (r, Left _) <- Map.toList roleObserved]
        actualPassRoles = Map.fromList [(r, u) | (r, Right u) <- Map.toList roleObserved]
    unless (actualFailRoles == expectedFailRoles) $
        fail
            ( label
                <> ": expected failing roles "
                <> show expectedFailRoles
                <> " but observed failing roles "
                <> show actualFailRoles
                <> "; full map="
                <> show roleObserved
            )
    let submitRoleBudgets =
            Map.union (Map.map deterministicMargin actualPassRoles) baseRoleBudgets
    params <- withinSecs 30 (label <> ": query params") $ queryProtocolParams (envProvider env)
    let aggregate = foldr addExUnits (ExUnits 0 0) (Map.elems submitRoleBudgets)
        maximumUnits = params ^. ppMaxTxExUnitsL
    unless (withinDeclared aggregate maximumUnits) $
        fail (label <> ": submit budgets exceed ppMaxTxExUnits: " <> show aggregate)
    submitPlan <- openFreshPlan setup (nonceLabel <> "-sub")
    (signedForSubmit, _, _) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup refundAmounts (Just submitRoleBudgets))
            env
            (label <> " submit")
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            submitPlan
    result <-
        withinSecs 60 (label <> ": submit refused control") $
            submitTx (envSubmitter env) signedForSubmit
    case result of
        Submitted txId ->
            fail (label <> ": node unexpectedly accepted negative control " <> show txId)
        Rejected rawReason -> do
            let reason = oneLine (B8.unpack rawReason)
            assertScriptRefusal label reason
            say
                ( "VARIANT=A CASE="
                    <> label
                    <> " OUTCOME=REFUSED"
                    <> " txId="
                    <> show (txIdTx signedForSubmit)
                    <> " paid="
                    <> show (sum refundAmounts)
                    <> " outputs="
                    <> show refundAmounts
                    <> " failing_roles="
                    <> show (Set.toList actualFailRoles)
                    <> " eval_by_role="
                    <> show roleObserved
                    <> " node_error="
                    <> reason
                )

doubleSatisfactionAndControlsJourney :: CheckpointEnv -> IO ()
doubleSatisfactionAndControlsJourney baseEnv = do
    setup <- setupCombinedState baseEnv
    let env = csEnv setup
        convictOwed = csConvictOwed setup
        returnOwed = csReturnOwed setup
        sumOwed = convictOwed + returnOwed
        maxOwed = max convictOwed returnOwed
        shortfall = sumOwed - maxOwed

    -- Step 1: Probe full-sum evaluation (without submitting) to measure valid
    -- passing ExUnits for all 7 script roles on this exact UTxO set.
    probePlan <- openFreshPlan setup "dsat-probe"
    (probeTx, probeExpected, probeObserved) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup [sumOwed] Nothing)
            env
            "dsat probe full-sum"
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            probePlan
    probeUnits <-
        requireExactAllRight
            "dsat probe full-sum"
            probeExpected
            probeObserved
    let passingRoleBudgets = Map.map deterministicMargin (toRoleBudgets setup probeTx probeUnits)

    -- Step 2: Negative control 1 — below return_owed (and >= convict_owed).
    -- Must be refused strictly by keri_application (application/spend.ak:286-325),
    -- while checkpoint_register passes.
    when (returnOwed > convictOwed) $
        runRefusedControl
            setup
            "below-return"
            "dsat-neg-ret"
            [returnOwed - 1]
            passingRoleBudgets
            (Set.singleton RoleRequestSpend)

    -- Step 3: Negative control 2 — below convict_owed (and therefore below both).
    -- Both checkpoint_register and keri_application must fail evaluation.
    runRefusedControl
        setup
        "below-convict"
        "dsat-neg-conv"
        [convictOwed - 1]
        passingRoleBudgets
        (Set.fromList [RoleCheckpointSpend, RoleRequestSpend])

    -- Step 4: Negative control 3 — split outputs summing >= return_owed while every
    -- single output is convict_owed - 1. Refused strictly by checkpoint_register
    -- (checkpoint_register.ak:551-568) while keri_application passes.
    when (returnOwed > convictOwed && convictOwed > 2_000_000) $ do
        let perOut = convictOwed - 1
            splitCount = fromInteger ((returnOwed `div` perOut) + 1)
        runRefusedControl
            setup
            "below-convict-only"
            "dsat-neg-conv-only"
            (replicate splitCount perOut)
            passingRoleBudgets
            (Set.singleton RoleCheckpointSpend)

    -- Step 5: The test transaction — one output to envRefund paying max(convict_owed, return_owed).
    evalPlan <- openFreshPlan setup "dsat-max-eval"
    (evalMaxTx, maxExpected, maxObserved) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup [maxOwed] Nothing)
            env
            "dsat max(owed) evaluate"
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            evalPlan
    unless (Map.keysSet maxObserved == maxExpected) $
        fail ("dsat max(owed): unexpected purpose set: " <> show (Map.keysSet maxObserved))
    let maxRoleObserved = Map.mapKeys (classifyPurpose setup evalMaxTx) maxObserved
        maxFailures = [(r, err) | (r, Left err) <- Map.toList maxRoleObserved]
    if null maxFailures
        then do
            submitPlan <- openFreshPlan setup "dsat-max-submit"
            txId <-
                submitTwoPassConvictVia
                    (combineConvictAndReturnHook setup [maxOwed] Nothing)
                    env
                    "dsat max(owed) submit"
                    (csCheckpointRef setup)
                    (csEnforcementRef setup)
                    (csActive setup)
                    (csConvictor setup)
                    submitPlan
            say
                ( "VARIANT=A CASE=max-owed OUTCOME=ACCEPTED"
                    <> " txId="
                    <> show txId
                    <> " convict_owed="
                    <> show convictOwed
                    <> " return_owed="
                    <> show returnOwed
                    <> " sum_owed="
                    <> show sumOwed
                    <> " paid="
                    <> show maxOwed
                    <> " shortfall="
                    <> show shortfall
                )
            readBackCombinedTx setup "max-owed" txId maxOwed
        else do
            submitPlan <- openFreshPlan setup "dsat-max-refused-submit"
            (signedMax, _, _) <-
                evaluateConvictVia
                    (combineConvictAndReturnHook setup [maxOwed] (Just passingRoleBudgets))
                    env
                    "dsat max(owed) refused submit"
                    (csCheckpointRef setup)
                    (csEnforcementRef setup)
                    (csActive setup)
                    (csConvictor setup)
                    submitPlan
            res <-
                withinSecs 60 "dsat max(owed): submit" $
                    submitTx (envSubmitter env) signedMax
            case res of
                Submitted txId ->
                    fail ("dsat max(owed): failed evaluation but node accepted " <> show txId)
                Rejected rawReason -> do
                    let reason = oneLine (B8.unpack rawReason)
                    assertScriptRefusal "dsat max(owed)" reason
                    say
                        ( "VARIANT=A CASE=max-owed OUTCOME=REFUSED"
                            <> " txId="
                            <> show (txIdTx signedMax)
                            <> " convict_owed="
                            <> show convictOwed
                            <> " return_owed="
                            <> show returnOwed
                            <> " sum_owed="
                            <> show sumOwed
                            <> " paid="
                            <> show maxOwed
                            <> " shortfall="
                            <> show shortfall
                            <> " eval_by_role="
                            <> show maxRoleObserved
                            <> " node_error="
                            <> reason
                        )

fullSumControlJourney :: CheckpointEnv -> IO ()
fullSumControlJourney baseEnv = do
    setup <- setupCombinedState baseEnv
    let env = csEnv setup
        convictOwed = csConvictOwed setup
        returnOwed = csReturnOwed setup
        sumOwed = convictOwed + returnOwed
    plan <- openFreshPlan setup "dsat-full-sum"
    txId <-
        submitTwoPassConvictVia
            (combineConvictAndReturnHook setup [sumOwed] Nothing)
            env
            "dsat full-sum positive control"
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            plan
    say
        ( "VARIANT=A CASE=full-sum OUTCOME=ACCEPTED"
            <> " txId="
            <> show txId
            <> " convict_owed="
            <> show convictOwed
            <> " return_owed="
            <> show returnOwed
            <> " sum_owed="
            <> show sumOwed
            <> " paid="
            <> show sumOwed
            <> " shortfall=0"
        )
    readBackCombinedTx setup "full-sum" txId sumOwed

-- ---------------------------------------------------------------------------
-- Variant B: two convictions in one transaction (same registry)
-- ---------------------------------------------------------------------------

classifyVariantB ::
    CheckpointEnv ->
    TxIn ->
    TxIn ->
    ConwayTx ->
    Purpose ->
    VariantBRole
classifyVariantB _env active1In active2In tx = \case
    ConwaySpending (AsIx i) ->
        let inputs = tx ^. bodyTxL . inputsTxBodyL
            txIn = Set.elemAt (fromIntegral i) inputs
         in if txIn == active1In
                then RoleBCheckpoint1Spend
                else
                    if txIn == active2In
                        then RoleBCheckpoint2Spend
                        else RoleBReservationSpend
    ConwayMinting _ -> RoleBCommitmentMint
    other -> RoleBReward other

{- | Hook that adds a second live checkpoint spend (with a @Convict@ redeemer)
into a conviction transaction for @active1@, keeping the single valid
@observer_enforcement@ / @observer_entitlement@ withdrawal pair naming
@active1@. When @sharedConvictorIndex@ is True, both @Convict@ redeemers name
output index 1 and the refund output pays @max(C1, C2)@; when False, @active2@
gets its own convictor payout output at index 5 and the refund output pays the
full sum @C1 + C2@.
-}
combineTwoConvictionsHook ::
    CheckpointEnv ->
    CheckpointInput ->
    CheckpointInput ->
    Integer ->
    Integer ->
    ByteString ->
    Bool ->
    Integer ->
    Map.Map VariantBRole ExUnits ->
    ConvictHook
combineTwoConvictionsHook env active1 active2 convict1Owed convict2Owed convictor sharedConvictorIndex refundPaid roleBudgets _validity plain = do
    params <-
        withinSecs 30 "dsat-B: query protocol parameters" $
            queryProtocolParams (envProvider env)
    pendingFacts2 <-
        requireJust
            "dsat-B: second checkpoint is not live"
            (convictedOf (checkpointFacts active2))
    pure $ \_passedBudgets -> do
        (tx, expected) <- plain Map.empty
        let body = tx ^. bodyTxL
            inputs = body ^. inputsTxBodyL
            active1In = fst (checkpointUtxo active1)
            active2In = fst (checkpointUtxo active2)
            active2Out = snd (checkpointUtxo active2)
            active2Coin = unCoin (active2Out ^. coinTxOutL)
            active2Assets = let MaryValue _ a = active2Out ^. valueTxOutL in a
            inputs' = Set.insert active2In inputs
            forward = \case
                ConwaySpending (AsIx i) ->
                    ConwaySpending
                        ( AsIx
                            ( fromIntegral
                                (Set.findIndex (Set.elemAt (fromIntegral i) inputs) inputs')
                            )
                        )
                other -> other
            active2SpendPurpose =
                ConwaySpending (AsIx (spendingIndex active2In inputs'))
            roleOf = \case
                ConwaySpending (AsIx i) ->
                    let txIn = Set.elemAt (fromIntegral i) inputs'
                     in if txIn == active1In
                            then RoleBCheckpoint1Spend
                            else
                                if txIn == active2In
                                    then RoleBCheckpoint2Spend
                                    else RoleBReservationSpend
                ConwayMinting _ -> RoleBCommitmentMint
                other -> RoleBReward other
            pendingOut2 =
                mkStateOutput
                    env
                    Active
                    (MaryValue (Coin checkpointMinAda) active2Assets)
                    (asPlcData (V2 pendingFacts2))
            convictor2Index = if sharedConvictorIndex then 1 else 5
        outputs <- case toList (body ^. outputsTxBodyL) of
            [o0, o1, o2, o3, o4] -> do
                unless (o3 ^. addrTxOutL == envRefund env) $
                    fail "dsat-B: expected refund output at index 3"
                unless (unCoin (o3 ^. coinTxOutL) == convict1Owed) $
                    fail "dsat-B: first checkpoint refund mismatch"
                unless (active2Coin - checkpointMinAda - registrationBond == convict2Owed) $
                    fail "dsat-B: second checkpoint refund mismatch"
                let refundOut = mkBasicTxOut (envRefund env) (inject (Coin refundPaid))
                    (extraConvictorOuts, extraConvictorCoin) =
                        if sharedConvictorIndex
                            then ([], 0)
                            else ([o1], registrationBond)
                    changeDelta =
                        convict1Owed
                            + active2Coin
                            - checkpointMinAda
                            - extraConvictorCoin
                            - refundPaid
                            - extraCombinedFee
                    o4' = o4 & valueTxOutL %~ addLovelace changeDelta
                pure
                    ( StrictSeq.fromList
                        ([o0, o1, o2, refundOut, pendingOut2] <> extraConvictorOuts <> [o4'])
                    )
            other ->
                fail ("dsat-B: expected 5 conviction outputs, got " <> show (length other))
        let Coin baseFee = body ^. feeTxBodyL
            Redeemers baseRedeemers = tx ^. witsTxL . rdmrsTxWitsL
            shifted = Map.mapKeys forward baseRedeemers
            defaultSpendUnits = ExUnits 2_000_000 1_200_000_000
            withSecond =
                Map.insert
                    active2SpendPurpose
                    ( ledgerData (convictSpendRedeemerData convictor convictor2Index)
                    , defaultSpendUnits
                    )
                    shifted
            appliedRedeemers =
                Redeemers $
                    Map.mapWithKey
                        ( \purpose (rdmrData, defUnits) ->
                            (rdmrData, Map.findWithDefault defUnits (roleOf purpose) roleBudgets)
                        )
                        withSecond
            integrity =
                computeScriptIntegrity
                    (Set.singleton PlutusV3)
                    params
                    appliedRedeemers
                    (tx ^. witsTxL . datsTxWitsL)
            edited =
                tx
                    & bodyTxL . inputsTxBodyL .~ inputs'
                    & bodyTxL . outputsTxBodyL .~ outputs
                    & bodyTxL . feeTxBodyL .~ Coin (baseFee + extraCombinedFee)
                    & bodyTxL . scriptIntegrityHashTxBodyL .~ integrity
                    & witsTxL . rdmrsTxWitsL .~ appliedRedeemers
            expected' = Set.insert active2SpendPurpose (Set.map forward expected)
        pure (edited, expected')

variantBTwoConvictionsJourney :: CheckpointEnv -> IO ()
variantBTwoConvictionsJourney baseEnv = do
    let env = baseEnv{envRefund = dedicatedRefundAddress}
    fixture <- loadConvictStoryFixture
    (otherAid, _) <- loadLifecycleFixture
    references <- deployRegisterReferences env
    checkpointRef <-
        requireJust "dsat-B: checkpoint_register reference is absent" (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <-
        requireJust "dsat-B: observer_enforcement reference is absent" (envEnforcementReference env)
    -- Checkpoint 1: registered, folded, and advanced twice in this registry.
    active1 <-
        prepareConvictActive
            env
            references
            checkpointRef
            advanceRef
            "DSAT-B1"
            fixture
    let key1 = checkpointKey env (rsRegistration (fsFirstRotation fixture))
    -- Checkpoint 2: booked and folded into the SAME registry with the SAME refund address.
    booking2 <- bookRegistration env otherAid
    fold2TxId <- retryExpired "dsat-B: second checkpoint fold" $ do
        (validity2, plannedAt2) <-
            wideValidity
                env
                (Just (requestProcessDeadline (bookingRecord booking2)))
                "dsat-B: second checkpoint fold"
        let foldPlan2 =
                FoldRequest
                    { foldBooking = booking2
                    , foldRegistered = [key1]
                    , foldTerminated = []
                    , foldState = Nothing
                    , foldValidity = validity2
                    , foldParty = folderParty
                    }
        submissionId
            <$> submitTwoPassPlanned
                (Just plannedAt2)
                folderParty
                env
                "dsat-B: second checkpoint fold"
                (buildFoldTx env foldPlan2)
    delivered2 <-
        pollOutput (envProvider env) fold2TxId [0] (holdsRegistrationToken env otherAid)
            >>= requireJust "dsat-B: second checkpoint did not settle"
    let active2Facts = registeredFacts env otherAid (bookingValidity booking2)
        active2 =
            CheckpointInput
                { checkpointUtxo = delivered2
                , checkpointDatum = inceptionDatum otherAid
                , checkpointFacts = active2Facts
                }
        convictor = beneficiaryPkh storyConvictor
        active1In = fst (checkpointUtxo active1)
        active2In = fst (checkpointUtxo active2)
        coin1 = unCoin (snd (checkpointUtxo active1) ^. coinTxOutL)
        coin2 = unCoin (snd (checkpointUtxo active2) ^. coinTxOutL)
        convict1Owed = coin1 - checkpointMinAda - registrationBond
        convict2Owed = coin2 - checkpointMinAda - registrationBond
    say
        ( "VARIANT=B SETUP refund_addr="
            <> show (envRefund env)
            <> " checkpoint1_in="
            <> show active1In
            <> " convict1_owed="
            <> show convict1Owed
            <> " checkpoint2_in="
            <> show active2In
            <> " convict2_owed="
            <> show convict2Owed
            <> " max_owed="
            <> show (max convict1Owed convict2Owed)
            <> " sum_owed="
            <> show (convict1Owed + convict2Owed)
        )
    -- Probe a single conviction of active1 to measure valid passing ExUnits.
    probePlan <-
        prepareLiveEntitlement
            env
            active1
            (fsConflictEvidence fixture)
            convictor
            (commitmentNonce "dsat-b-probe")
    (probeTx, probeExpected, probeObserved) <-
        evaluateConvictVia
            (\_ plain -> pure plain)
            env
            "dsat-B probe single conviction"
            checkpointRef
            enforcementRef
            active1
            convictor
            probePlan
    probeUnits <-
        requireExactAllRight "dsat-B probe single conviction" probeExpected probeObserved
    let singleRoleBudgets =
            Map.map deterministicMargin $
                Map.mapKeys (classifyVariantB env active1In active2In probeTx) probeUnits
        cp1Units =
            Map.findWithDefault (ExUnits 1_000_000 500_000_000) RoleBCheckpoint1Spend singleRoleBudgets
        twoConvictBudgets =
            Map.insert RoleBCheckpoint2Spend cp1Units singleRoleBudgets
    params <- withinSecs 30 "dsat-B: query params" $ queryProtocolParams (envProvider env)
    let aggregate = foldr addExUnits (ExUnits 0 0) (Map.elems twoConvictBudgets)
    unless (withinDeclared aggregate (params ^. ppMaxTxExUnitsL)) $
        fail ("dsat-B: budgets exceed ppMaxTxExUnits: " <> show aggregate)

    let runVariantBCase label nonceLabel sharedConvictor refundPaid = do
            plan <-
                prepareLiveEntitlement
                    env
                    active1
                    (fsConflictEvidence fixture)
                    convictor
                    (commitmentNonce nonceLabel)
            (signedTx, expected, observed) <-
                evaluateConvictVia
                    ( combineTwoConvictionsHook
                        env
                        active1
                        active2
                        convict1Owed
                        convict2Owed
                        convictor
                        sharedConvictor
                        refundPaid
                        twoConvictBudgets
                    )
                    env
                    label
                    checkpointRef
                    enforcementRef
                    active1
                    convictor
                    plan
            unless (Map.keysSet observed == expected) $
                fail (label <> ": unexpected purpose set: " <> show (Map.keysSet observed))
            let byRole = Map.mapKeys (classifyVariantB env active1In active2In signedTx) observed
                failRoles = Set.fromList [r | (r, Left _) <- Map.toList byRole]
            unless (failRoles == Set.singleton RoleBCheckpoint2Spend) $
                fail
                    ( label
                        <> ": expected ONLY RoleBCheckpoint2Spend to fail, observed "
                        <> show failRoles
                        <> "; full="
                        <> show byRole
                    )
            res <- withinSecs 60 (label <> ": submit") $ submitTx (envSubmitter env) signedTx
            case res of
                Submitted txId ->
                    fail (label <> ": node unexpectedly accepted two convictions in one tx: " <> show txId)
                Rejected rawReason -> do
                    let reason = oneLine (B8.unpack rawReason)
                    assertScriptRefusal label reason
                    say
                        ( "VARIANT=B CASE="
                            <> label
                            <> " OUTCOME=REFUSED"
                            <> " txId="
                            <> show (txIdTx signedTx)
                            <> " shared_convictor_index="
                            <> show sharedConvictor
                            <> " paid_refund="
                            <> show refundPaid
                            <> " failing_roles="
                            <> show (Set.toList failRoles)
                            <> " eval_by_role="
                            <> show byRole
                            <> " node_error="
                            <> reason
                        )

    runVariantBCase
        "two-convictions-shared-payouts"
        "dsat-b-shared"
        True
        (max convict1Owed convict2Owed)
    runVariantBCase
        "two-convictions-full-payouts"
        "dsat-b-full"
        False
        (convict1Owed + convict2Owed)
