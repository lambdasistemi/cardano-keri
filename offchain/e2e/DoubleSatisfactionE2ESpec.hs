{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : DoubleSatisfactionE2ESpec
Description : Devnet regression of the double satisfaction of refund checks (#757)

A conviction and an expired request return can be made in one transaction for one refund address. The checkpoint
owes that address the bond and the pool, the request owes it everything but the tip, and the two checks used to count
the same output. Every payment a step owes is now made by an output that carries no token and exactly the repayment
datum naming the input the step spends, so one output pays one step.

One journey on one chain, the refund address of the checkpoint and of the expired request being the same:

* one output of the larger amount, naming the checkpoint, the request or neither, is refused, and only the script
  whose payment is missing refuses;
* either payment one lovelace short is refused by the script it is short for alone;
* two outputs of the full sum, each naming its own input, are accepted and read back from the chain.

Each refusal is a phase-2 script failure of the named scripts: the harness evaluates the transaction per purpose,
asserts which purposes fail, and only then submits it to the node.
-}
module DoubleSatisfactionE2ESpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    RegistrationData (..),
    SpendAction (..),
    spendActionData,
 )
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
 )
import Cardano.KERI.AID.Checkpoint.Entitlement (EntitledEnforcementPlan (..))
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda, withValue)
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex, tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    ValidityPlan (..),
    plutusAddressOf,
 )
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisSignKey)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    feeTxBodyL,
    collateralInputsTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
    referenceInputsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (datsTxWitsL, rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (Testnet), TxIx (..))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (bodyTxL)
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Setup (keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Cardano.Tx.Balance (computeScriptIntegrity)
import Control.Concurrent (threadDelay)
import Control.Monad (forM_, unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Foldable (toList)
import Data.List (isInfixOf, isPrefixOf)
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
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

type Purpose = ConwayPlutusPurpose AsIx ConwayEra

-- | Semantic script role in the combined transaction, stable across fresh reservations.
data ScriptRole
    = RoleCheckpointSpend
    | RoleRequestSpend
    | RoleReservationSpend
    | RoleCommitmentMint
    | RoleApplicationMint
    | RoleReward !Purpose
    deriving stock (Eq, Ord, Show)

-- | The input a payment to the refund address names by its repayment datum, if it names one.
data Names = NamesCheckpoint | NamesRequest | NamesNothing
    deriving stock (Eq, Show)

-- | One output paying the refund address: how much, and whom it names.
data Payment = Payment
    { paymentAmount :: !Integer
    , paymentNames :: !Names
    }
    deriving stock (Eq, Show)

spec :: Spec
spec =
    describe "double-satisfaction: conviction refund" $ do
        around stagedCheckpointDevnet $
            it "#757 a conviction and an expired request return to one refund address are paid by one output each" $
                doubleSatisfactionJourney
        around stagedCheckpointDevnetPair $
            it "#757 two convictions of two deployments in one transaction are paid by one output each" $
                twoDeploymentsJourney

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
and replaces the conviction's refund output with the given payments to
@envRefund@, each naming the input it says it names. Preserves exact lovelace and asset conservation and renumbers all
spending and minting redeemers cleanly.
-}
combineConvictAndReturnHook ::
    CombinedSetup ->
    [Payment] ->
    Maybe (Map.Map ScriptRole ExUnits) ->
    ConvictHook
combineConvictAndReturnHook setup payments fixedRoleBudgets validity plain = do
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
                let totalPaid = sum (map paymentAmount payments)
                    refundOuts =
                        [ case names of
                            NamesCheckpoint -> repaymentOutput (envRefund env) amt (fst (checkpointUtxo (csActive setup)))
                            NamesRequest -> repaymentOutput (envRefund env) amt requestIn
                            NamesNothing -> mkBasicTxOut (envRefund env) (inject (Coin amt))
                        | Payment amt names <- payments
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

-- | Read back every output of the accepted combined transaction from the chain and verify that both inputs were spent.
readBackCombinedTx ::
    CombinedSetup ->
    String ->
    TxId ->
    [Payment] ->
    IO ()
readBackCombinedTx setup label txId payments = do
    let env = csEnv setup
        prov = envProvider env
        outputCount = 3 + length payments + 1
        refs = [TxIn txId (TxIx (fromIntegral i)) | i <- [0 .. outputCount - 1]]
        pollAll :: Int -> IO (Map.Map TxIn (TxOut ConwayEra))
        pollAll remaining = do
            found <- withinSecs 30 (label <> ": read back outputs") $ queryUTxOByTxIn prov (Set.fromList refs)
            if Map.size found == outputCount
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
        checkpointIn = fst (checkpointUtxo (csActive setup))
        requestIn = fst (bookingOutput (csExpiredBooking setup))
        namedInput = \case
            NamesCheckpoint -> Just checkpointIn
            NamesRequest -> Just requestIn
            NamesNothing -> Nothing
    out1 <- outputAt 1
    out2 <- outputAt 2
    let aidName = checkpointToken env (checkpointDatum (csActive setup))
    unless (unCoin (out1 ^. coinTxOutL) == registrationBond && inlineDatumOf out1 == Just (repaymentDatumOf checkpointIn)) $
        fail (label <> ": convictor output is not the bond naming the checkpoint")
    unless
        ( out2 ^. addrTxOutL == roleAddress env Active
            && hasAsset (statePolicyId env) aidName out2
            && unCoin (out2 ^. coinTxOutL) == checkpointMinAda
        )
        $ fail (label <> ": pending termination output mismatch")
    case extractDatum out2 of
        Just (V2 TerminationPending{}) -> pure ()
        other -> fail (label <> ": pending output datum is not TerminationPending: " <> show other)
    forM_ (zip [3 ..] payments) $ \(index, Payment amount names) -> do
        out <- outputAt index
        unless
            ( out ^. addrTxOutL == envRefund env
                && unCoin (out ^. coinTxOutL) == amount
                && let MaryValue _ ma = out ^. valueTxOutL in ma == mempty
                && inlineDatumOf out == (repaymentDatumOf <$> namedInput names)
            )
            $ fail
                ( label
                    <> ": refund output "
                    <> show index
                    <> " mismatch: got addr="
                    <> show (out ^. addrTxOutL)
                    <> " coin="
                    <> show (unCoin (out ^. coinTxOutL))
                    <> " datum="
                    <> show (inlineDatumOf out)
                )
    -- Confirm both protocol inputs (checkpoint and registration request) are spent.
    remainingInputs <-
        withinSecs 30 (label <> ": check inputs spent") $
            queryUTxOByTxIn prov (Set.fromList [checkpointIn, requestIn])
    unless (Map.null remainingInputs) $
        fail (label <> ": expected checkpoint and request inputs to be spent, still present: " <> show (Map.keys remainingInputs))
    say
        ( "READBACK case="
            <> label
            <> " txId="
            <> show txId
            <> " payments="
            <> show payments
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
    [Payment] ->
    Map.Map ScriptRole ExUnits ->
    Set.Set ScriptRole ->
    IO ()
runRefusedControl setup label nonceLabel payments baseRoleBudgets expectedFailRoles = do
    let env = csEnv setup
    plan <- openFreshPlan setup nonceLabel
    (candidate, expected, observed) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup payments (Just baseRoleBudgets))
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
            (combineConvictAndReturnHook setup payments (Just submitRoleBudgets))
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
                    <> show (sum (map paymentAmount payments))
                    <> " payments="
                    <> show payments
                    <> " failing_roles="
                    <> show (Set.toList actualFailRoles)
                    <> " eval_by_role="
                    <> show roleObserved
                    <> " node_error="
                    <> reason
                )


{- | The journey: a conviction and an expired request return to one refund address, refused when the payments are not
one output each, accepted when they are.
-}
doubleSatisfactionJourney :: CheckpointEnv -> IO ()
doubleSatisfactionJourney baseEnv = do
    setup <- setupCombinedState baseEnv
    let env = csEnv setup
        convictOwed = csConvictOwed setup
        returnOwed = csReturnOwed setup
        sumOwed = convictOwed + returnOwed
        maxOwed = max convictOwed returnOwed
        full = [Payment convictOwed NamesCheckpoint, Payment returnOwed NamesRequest]

    -- Probe the accepted shape by evaluation, without submitting it, to measure the passing units of every script of the
    -- combined transaction on this exact set of outputs.
    probePlan <- openFreshPlan setup "dsat-probe"
    (probeTx, probeExpected, probeObserved) <-
        evaluateConvictVia
            (combineConvictAndReturnHook setup full Nothing)
            env
            "dsat probe two tagged outputs"
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            probePlan
    probeUnits <- requireExactAllRight "dsat probe two tagged outputs" probeExpected probeObserved
    let passingRoleBudgets = Map.map deterministicMargin (toRoleBudgets setup probeTx probeUnits)
        refused label nonce payments failing =
            runRefusedControl setup label nonce payments passingRoleBudgets (Set.fromList failing)

    -- One output of the larger amount: whichever input it names, the other step has no payment of its own.
    refused "one-output-naming-the-checkpoint" "dsat-one-cp" [Payment maxOwed NamesCheckpoint] [RoleRequestSpend]
    refused "one-output-naming-the-request" "dsat-one-rq" [Payment maxOwed NamesRequest] [RoleCheckpointSpend]
    refused "one-output-naming-nothing" "dsat-one-none" [Payment maxOwed NamesNothing] [RoleCheckpointSpend, RoleRequestSpend]
    -- The full sum in one output, however it is named.
    refused "full-sum-in-one-output" "dsat-sum" [Payment sumOwed NamesCheckpoint] [RoleRequestSpend]
    -- Either payment one lovelace short: only the script it is short for refuses.
    refused "return-one-lovelace-short" "dsat-short-ret" [Payment convictOwed NamesCheckpoint, Payment (returnOwed - 1) NamesRequest] [RoleRequestSpend]
    refused "conviction-one-lovelace-short" "dsat-short-conv" [Payment (convictOwed - 1) NamesCheckpoint, Payment returnOwed NamesRequest] [RoleCheckpointSpend]

    -- Two outputs of the full sum, each naming its own input: accepted, and read back from the chain.
    submitPlan <- openFreshPlan setup "dsat-accepted"
    txId <-
        submitTwoPassConvictVia
            (combineConvictAndReturnHook setup full Nothing)
            env
            "dsat two tagged outputs"
            (csCheckpointRef setup)
            (csEnforcementRef setup)
            (csActive setup)
            (csConvictor setup)
            submitPlan
    say
        ( "CASE=two-tagged-outputs OUTCOME=ACCEPTED txId="
            <> show txId
            <> " convict_owed="
            <> show convictOwed
            <> " return_owed="
            <> show returnOwed
            <> " paid="
            <> show sumOwed
        )
    readBackCombinedTx setup "two-tagged-outputs" txId full

-- ---------------------------------------------------------------------------
-- Two convictions of two deployments in one transaction
-- ---------------------------------------------------------------------------

-- | One deployment of the pair, prepared for a conviction: a live checkpoint whose refund address is the dedicated one.
data Deployment = Deployment
    { dpEnv :: !CheckpointEnv
    , dpCheckpointRef :: !(TxIn, TxOut ConwayEra)
    , dpEnforcementRef :: !(TxIn, TxOut ConwayEra)
    , dpActive :: !CheckpointInput
    }

prepareDeployment :: String -> ConvictStoryFixture -> CheckpointEnv -> IO Deployment
prepareDeployment label fixture baseEnv = do
    let env = baseEnv{envRefund = dedicatedRefundAddress}
    references <- deployRegisterReferences env
    checkpointRef <-
        requireJust (label <> ": checkpoint_register reference is absent") (listToMaybe references)
    advanceRef <- requireMoveReferences env
    enforcementRef <-
        requireJust (label <> ": observer_enforcement reference is absent") (envEnforcementReference env)
    active <- prepareConvictActive env references checkpointRef advanceRef label fixture
    pure
        Deployment
            { dpEnv = env
            , dpCheckpointRef = checkpointRef
            , dpEnforcementRef = enforcementRef
            , dpActive = active
            }

{- | Two convictions, one of each deployment, as one transaction, evaluated by the node without submission: what each purpose answered,
by the name the merge gives it. The transaction is built from two reservations opened one after the other, over the interval both
allow; when the reservations do not overlap the attempt is made again.
-}
-- | What the node answered, by the name of the purpose.
type Verdicts = Map.Map String (Either String ExUnits)

-- | The merged transaction with tagged payments and with the datums of its payments removed, and each conviction alone.
data PairObservation = PairObservation
    { poTagged :: Verdicts
    , poUntagged :: Verdicts
    , poAlone :: [(String, Verdicts)]
    , poAtMergedOffsets :: Verdicts
    -- ^ the second conviction as built for the merged transaction, evaluated alone: a control
    }

evaluatePair :: Deployment -> Deployment -> ConvictStoryFixture -> String -> IO PairObservation
evaluatePair first second fixture label = go (3 :: Int)
  where
    convictor = beneficiaryPkh storyConvictor
    secondBase = 5
    go attempts = do
        let nonce side = commitmentNonce (label <> "-" <> side <> "-" <> show attempts)
        plan1 <-
            prepareLiveEntitlementAt 0 (dpEnv first) (dpActive first) (fsConflictEvidence fixture) convictor (nonce "1")
        plan2 <-
            prepareLiveEntitlementAt secondBase (dpEnv second) (dpActive second) (fsConflictEvidence fixture) convictor (nonce "2")
        (reservation1, resolved1) <- liveReservation (dpEnv first) label plan1
        (reservation2, resolved2) <- liveReservation (dpEnv second) label plan2
        validity1 <- reservationSpanValidity (dpEnv first) label resolved1
        validity2 <- reservationSpanValidity (dpEnv second) label resolved2
        let validity =
                ValidityPlan
                    { lowerSlot = max (lowerSlot validity1) (lowerSlot validity2)
                    , upperSlot = min (upperSlot validity1) (upperSlot validity2)
                    , lowerPosixMs = max (lowerPosixMs validity1) (lowerPosixMs validity2)
                    , upperPosixMs = min (upperPosixMs validity1) (upperPosixMs validity2)
                    }
        if lowerSlot validity >= upperSlot validity
            then do
                when (attempts <= 1) $
                    fail (label <> ": the two reservations never share a validity interval")
                say (label <> ": the reservations do not overlap, opening them again")
                go (attempts - 1)
            else do
                (txFirst, expectedFirst) <-
                    buildConvictStoryTxAt
                        0
                        []
                        Map.empty
                        (dpEnv first)
                        (dpCheckpointRef first)
                        (dpEnforcementRef first)
                        reservation1
                        (dpActive first)
                        convictor
                        plan1
                        validity
                let bodyFirst = txFirst ^. bodyTxL
                    taken =
                        toList (bodyFirst ^. collateralInputsTxBodyL)
                            <> [ txIn
                               | txIn <- toList (bodyFirst ^. inputsTxBodyL)
                               , txIn `notElem` [fst (checkpointUtxo (dpActive first)), fst reservation1]
                               ]
                (txSecond, expectedSecond) <-
                    buildConvictStoryTxAt
                        secondBase
                        taken
                        Map.empty
                        (dpEnv second)
                        (dpCheckpointRef second)
                        (dpEnforcementRef second)
                        reservation2
                        (dpActive second)
                        convictor
                        plan2
                        validity
                params <- withinSecs 30 (label <> ": query protocol parameters") $ queryProtocolParams (envProvider (dpEnv first))
                let (merged, expected, roles) =
                        mergeConvictions
                            params
                            convictor
                            ShareNothing
                            BuiltConviction
                                { bcEnv = dpEnv first
                                , bcStateIn = fst (checkpointUtxo (dpActive first))
                                , bcReservationIn = fst reservation1
                                , bcTx = txFirst
                                , bcExpected = expectedFirst
                                }
                            BuiltConviction
                                { bcEnv = dpEnv second
                                , bcStateIn = fst (checkpointUtxo (dpActive second))
                                , bcReservationIn = fst reservation2
                                , bcTx = txSecond
                                , bcExpected = expectedSecond
                                }
                payeeKey <- beneficiarySignKey label (eepBountyPayee plan1)
                let sign = addKeyWitness payeeKey . addKeyWitness genesisSignKey
                    -- one verdict for each purpose, under a name that no other purpose of the transaction has
                    namesOf tag purposes = Map.fromList [(purpose, tag <> ":" <> show purpose) | purpose <- Set.toList purposes]
                    evaluated name tx names expectedSet = do
                        observed <- withinSecs 120 (label <> ": evaluate " <> name) $ evaluateTx (envProvider (dpEnv first)) (sign tx)
                        unless (Map.keysSet observed == expectedSet) $
                            fail (label <> ": " <> name <> ": unexpected purpose set: " <> show (Map.keysSet observed))
                        let verdicts = [(Map.findWithDefault (show purpose) purpose names, either (Left . show) Right verdict) | (purpose, verdict) <- Map.toList observed]
                        unless (length verdicts == Map.size (Map.fromList verdicts)) $
                            fail (label <> ": " <> name <> ": two purposes share a name, a verdict would be lost")
                        pure (Map.fromList verdicts)
                    -- only the datums of the payments: a repayment datum is the fourth constructor; the successor datums stay
                    isRepayment output = case inlineDatumOf output of
                        Just (Constr 3 _) -> True
                        _ -> False
                    withoutRepaymentDatums = merged & bodyTxL . outputsTxBodyL %~ fmap (\output -> if isRepayment output then output & datumTxOutL .~ Ledger.NoDatum else output)
                    paymentCount = length (filter isRepayment (toList (merged ^. bodyTxL . outputsTxBodyL)))
                unless (paymentCount >= 2 * 2) $
                    fail (label <> ": expected at least the convictor and the refund output of both convictions to carry repayment datums, found " <> show paymentCount)
                unless (Map.keysSet roles == expected) $
                    fail (label <> ": a purpose has no name: " <> show (Set.difference expected (Map.keysSet roles)))
                tagged <- evaluated "tagged payments" merged roles expected
                untagged <- evaluated "payments without the datum" withoutRepaymentDatums roles expected
                aloneFirst <- evaluated "first conviction alone" txFirst (namesOf "first" expectedFirst) expectedFirst
                -- control: the second conviction as built for the merged transaction (its outputs at 5 and 6) does not stand alone
                atMergedOffsets <- evaluated "second conviction alone at the merged offsets" txSecond (namesOf "second-at-merged-offsets" expectedSecond) expectedSecond
                -- the second conviction alone, with a reservation committed to the refund index of its own outputs
                plan3 <-
                    prepareLiveEntitlementAt 0 (dpEnv second) (dpActive second) (fsConflictEvidence fixture) convictor (commitmentNonce (label <> "-3-" <> show attempts))
                (reservation3, resolved3) <- liveReservation (dpEnv second) label plan3
                validity3 <- reservationSpanValidity (dpEnv second) label resolved3
                (txThird, expectedThird) <-
                    buildConvictStoryTxAt 0 [] Map.empty (dpEnv second) (dpCheckpointRef second) (dpEnforcementRef second) reservation3 (dpActive second) convictor plan3 validity3
                aloneSecond <- evaluated "second conviction alone" txThird (namesOf "second" expectedThird) expectedThird
                pure
                    PairObservation
                        { poTagged = tagged
                        , poUntagged = untagged
                        , poAlone = [("first", aloneFirst), ("second", aloneSecond)]
                        , poAtMergedOffsets = atMergedOffsets
                        }

twoDeploymentsJourney :: (CheckpointEnv, CheckpointEnv) -> IO ()
twoDeploymentsJourney (env1, env2) = do
    fixture <- loadConvictStoryFixture
    first <- prepareDeployment "DSAT-P1" fixture env1
    second <- prepareDeployment "DSAT-P2" fixture env2
    observation <- evaluatePair first second fixture "DSAT-pair"
    let failingOf = Set.fromList . map fst . filter (either (const True) (const False) . snd) . Map.toList
        commitmentFamily name = any (`isPrefixOf` name) ["reservation-spend-", "entitlement-observer-", "enforcement-observer-", "commitment-mint"]
        isCheckpointSpend = isPrefixOf "checkpoint-spend-"
        failing = failingOf (poTagged observation)
        failingCheckpoints = Set.filter isCheckpointSpend failing
        passingCheckpoints = Set.filter isCheckpointSpend (Map.keysSet (poTagged observation)) Set.\\ failing
        failingUntagged = failingOf (poUntagged observation)
    say ("PAIR tagged failing=" <> show (Set.toList failing) <> " untagged failing=" <> show (Set.toList failingUntagged) <> " verdicts=" <> show (poTagged observation))
    -- the payments are right: each conviction alone, built with its own output indexes and its own envelope, passes every purpose
    forM_ (poAlone observation) $ \(which, verdicts) -> do
        when (Map.null verdicts) $ fail ("the " <> which <> " conviction alone was not evaluated")
        unless (Set.null (failingOf verdicts)) $
            fail ("the " <> which <> " conviction alone is refused: " <> show (Set.toList (failingOf verdicts)))
    -- control: the second conviction as built for the merged transaction does not stand alone, so the check above would show a refusal
    when (Set.null (failingOf (poAtMergedOffsets observation))) $
        fail "the second conviction built for the merged offsets passes alone: the standalone check cannot tell a wrong build"
    say ("PAIR control at merged offsets failing=" <> show (Set.toList (failingOf (poAtMergedOffsets observation))))
    -- at most one checkpoint spend fails (the one the shared envelope does not name), and the other passes
    unless (Set.size failingCheckpoints <= 1 && Set.size passingCheckpoints >= 1) $
        fail ("expected one checkpoint spend to pass and at most one to fail, observed failing " <> show (Set.toList failingCheckpoints))
    -- the exact set, as observed: the reveals of both reservations and the entitlement observer refuse a second marker burn, and the
    -- checkpoint spend the shared envelope does not name refuses the envelope
    when (failing /= Set.fromList ["checkpoint-spend-2", "entitlement-observer-2", "reservation-spend-1", "reservation-spend-2"]) $
        fail ("the refusing purposes are not those of the single marker burn and the shared envelope: " <> show (Set.toList failing))
    -- every other failing purpose belongs to the commitment policy
    let others = Set.filter (not . commitmentFamily) (failing Set.\\ failingCheckpoints)
    unless (Set.null others) $
        fail ("a purpose that is neither a checkpoint spend nor part of the commitment policy failed: " <> show (Set.toList others))
    when (Set.null (Set.filter commitmentFamily failing)) $
        fail "the commitment policy did not refuse two markers burned in one transaction"
    -- the control: without the datums the checkpoint spend that passed is refused, so its payment check is live
    forM_ passingCheckpoints $ \name ->
        unless (Set.member name failingUntagged) $
            fail (name <> " passes without the repayment datums: its payment check does not read them")

-- ---------------------------------------------------------------------------
-- The repayment datum, written here from the model's reading and not taken from the builders under test
-- ---------------------------------------------------------------------------

{- | The inline datum of a payment that names the spent input it repays: the fourth constructor of the application's held datum,
carrying the output reference (transaction id, output index). Written out here so that the expectation does not come from the code
the specification checks.
-}
repaymentDatumOf :: TxIn -> Data
repaymentDatumOf (TxIn (TxId txid) (TxIx index)) =
    Constr 3 [Constr 0 [B (hashToBytes (extractHash txid)), I (fromIntegral index)]]

-- | An output that pays lovelace alone, to the address, with the datum that names the spent input.
repaymentOutput :: Addr -> Integer -> TxIn -> TxOut ConwayEra
repaymentOutput payee lovelace spent =
    mkBasicTxOut payee (inject (Coin lovelace))
        & datumTxOutL .~ mkInlineDatum (repaymentDatumOf spent)
