{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Checkpoint.ReferenceInputMargins
Description : The margins of a rotation and a freeze with one more reference input, for the end-to-end suite
-}
module E2E.Checkpoint.ReferenceInputMargins (
    referenceInputMarginsRotationFixture,
    referenceInputMarginsRotationLargest,
    referenceInputMarginsFreeze,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.KERI.AID.Application (OutputReference (..), RegistryIdentity (..))
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    KeyStateView (..),
    keyMaterialOf,
    rotatedLive,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Freeze (FreezeEvidence (..), frozenLive)
import Cardano.KERI.AID.Checkpoint.Registration (
    RegistrationEvidence (..),
    hex6,
    listJson,
 )
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..))
import Cardano.KERI.AID.Checkpoint.Wire (advanceEvidenceData, asPlcData, freezeEvidenceData)
import Cardano.KERI.AID.E2E.Script (ScriptArtifact (..), extractCompiledCodeExact, loadBlueprint)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    inceptionFromEvent,
    parseInceptionExport,
 )
import Cardano.KERI.Deployment.RefusalAt (purposeName)
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Chain (rotationDenominatorLimit)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (scriptExUnits, tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (scriptOfProgram)
import Cardano.Ledger.Address (AccountAddress (..), AccountId (..), Addr (..), Withdrawals (..))
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..), TxDats (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (mkBasicTx, txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralReturnTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    mkBasicTxBody,
    outputsTxBodyL,
    referenceInputsTxBodyL,
    totalCollateralTxBodyL,
    withdrawalsTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    coinTxOutL,
    datumTxOutL,
    getMinCoinTxOut,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (
    Inject (..),
    Network (Testnet),
    StrictMaybe (SNothing),
    TxIx (..),
 )
import Cardano.Ledger.Binary (serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.PParams (ppMaxRefScriptSizePerTxG)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (
    Script,
    bodyTxL,
    eraProtVerLow,
    fromNativeScript,
    hashScript,
    ppMaxTxSizeL,
 )
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (asWitness)
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.Shelley.Scripts (pattern RequireSignature)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness, genesisSignKey, keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Tx.Balance (
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTx,
    balanceTxWith,
    computeScriptIntegrity,
    refScriptsSize,
 )
import Control.Exception (SomeException, try)
import Control.Monad (forM, forM_, unless)
import Data.Bifunctor qualified as Bifunctor
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict qualified as Map
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text.Encoding qualified as Text
import Data.Word (Word8)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import E2E.Registry.Denominators
import KERI.CESR (qb64Aid, qb64Verkey)
import Lens.Micro ((%~), (&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (computeScriptHash, mkInlineDatum, scriptHashBytes)
import System.Environment (lookupEnv)

-- ---------------------------------------------------------------------------------------------------------------------
-- #699: the margins of a rotation and a freeze with one more reference input
-- ---------------------------------------------------------------------------------------------------------------------

-- | The execution units of each redeemer of a transaction, by purpose.
type MarginUnits = Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits

-- | The registry record the measurement places on the devnet: an output holding one marker token and an inline datum.
data RegistryRecord = RegistryRecord
    { rrOutput :: !(TxIn, TxOut ConwayEra)
    , rrMarkerPolicy :: !PolicyID
    , rrDatum :: !PLC.Data
    }

{- | The first transaction of a family (one for each number of extra lovelace) whose id is the wanted one. A transaction's id is part of the script
context its scripts read, and the ids of a run depend on its clock: the order of ids that matters to a measurement is fixed by construction, not left
to the run.
-}
groundTx :: String -> (Integer -> Either String ConwayTx) -> (TxId -> Bool) -> IO ConwayTx
groundTx label family wanted = go 0
  where
    go extra
        | extra > 20_000 = fail (label <> ": no transaction of the family has the wanted id")
        | otherwise = case family extra of
            Left failure -> fail failure
            Right tx
                | wanted (txIdTx tx) -> dbg ("[#699] GROUND " <> label <> ": the id wanted after " <> show extra <> " extra lovelace") >> pure tx
                | otherwise -> go (extra + 1)

-- | The party that pays the measured transactions: a key of its own, whose wallet is one output of lovelace alone.
measurementParty :: Word8 -> Party
measurementParty tag = Party (Addr Testnet (KeyHashObj (keyHashFromSignKey key)) StakeRefNull) key
  where
    key = mkSignKey (BS.replicate 32 tag)

{- | Fund a measurement payer with one output whose id sorts on the wanted side of the checkpoint the move spends: the transaction's inputs are
sorted by id and the scripts' cost depends on that order, so the order is fixed by construction. Returns once the output is on the chain.
-}
fundMeasurementPayer :: CheckpointEnv -> String -> Party -> TxIn -> Ordering -> IO ()
fundMeasurementPayer env label payer spent wanted = do
    params <- withinSecs 30 (label <> ": query parameters") (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 (label <> ": query wallet") (queryUTxOs (envProvider env) (envOwner env))
    funding <- requireJust (label <> ": no plain wallet output funds the payer") (largestFirst (filter (plainFunding . snd) wallet))
    let family extra =
            Bifunctor.bimap
                (((label <> ": balance failed: ") <>) . show)
                balancedTx
                (balanceTx params [funding] [] (envOwner env) (mkBasicTx (mkBasicTxBody & outputsTxBodyL .~ StrictSeq.singleton (mkBasicTxOut (partyAddr payer) (inject (Coin (100_000_000 + extra)))))))
    tx <- groundTx label family (\txId -> compare (TxIn txId (TxIx 0)) spent == wanted)
    txId <- submitSettling env label tx
    _ <- pollOutput (envProvider env) txId [0] (const True) >>= requireJust (label <> ": the payer's output did not settle")
    dbg ("[#699] PAYER " <> label <> ": " <> show (TxIn txId (TxIx 0)) <> " sorts " <> show wanted <> " the checkpoint " <> show spent)

-- | The name of the marker token of the registry record.
recordMarkerName :: ByteString
recordMarkerName = "registry-record"

{- | The datum of the record: the registry identity (the state policy and the registry's name), the state script hash, the
application policy, the registry's seed reference and the checkpoint policy. The singular#855 record names the first
three at least.
-}
registryRecordDatum :: CheckpointEnv -> PLC.Data
registryRecordDatum env =
    PLC.Constr
        0
        [ PLC.Constr 0 [PLC.B (registryStatePolicy (registryIdentity env)), PLC.B (registryName (registryIdentity env))]
        , PLC.B (scriptHashBytes (envStateHash env))
        , PLC.B (policyBytes (applicationPolicy env))
        , PLC.Constr 0 [PLC.B (outputTransactionId (registrySeed env)), PLC.I (outputIndex (registrySeed env))]
        , PLC.B (policyBytes (envCheckpointPolicy env))
        ]

-- | An output that may fund a transaction: lovelace alone, no datum, no reference script.
plainFunding :: TxOut ConwayEra -> Bool
plainFunding out =
    out ^. referenceScriptTxOutL == SNothing
        && out ^. datumTxOutL == Ledger.NoDatum
        && (let MaryValue _ assets = out ^. valueTxOutL in assets == mempty)

-- | Place the registry record on the devnet: one transaction mints the marker token under a native script of the owner's key and pays it, with the datum, to the owner's address.
placeRegistryRecord :: CheckpointEnv -> [TxIn] -> IO RegistryRecord
placeRegistryRecord env others = do
    params <- withinSecs 30 "record: query parameters" (queryProtocolParams (envProvider env))
    wallet <- withinSecs 30 "record: query wallet" (queryUTxOs (envProvider env) (envOwner env))
    funding <- requireJust "record: no plain wallet output funds the record" (largestFirst (filter (plainFunding . snd) wallet))
    let script = fromNativeScript (RequireSignature (asWitness (keyHashFromSignKey genesisSignKey))) :: Script ConwayEra
        policy = PolicyID (hashScript @ConwayEra script)
        datum = registryRecordDatum env
        marker = tokenValue policy recordMarkerName 1
        withCoin coin =
            mkBasicTxOut (envOwner env) (MaryValue (Coin coin) marker)
                & datumTxOutL .~ mkInlineDatum datum
        settle coin = max coin (unCoin (getMinCoinTxOut params (withCoin coin)))
        minimumCoin = settle (settle (settle 0))
        family extra =
            let body =
                    mkBasicTxBody
                        & outputsTxBodyL .~ StrictSeq.singleton (withCoin (minimumCoin + extra))
                        & mintTxBodyL .~ marker
                tx = mkBasicTx body & witsTxL . scriptTxWitsL .~ Map.singleton (hashScript script) script
             in Bifunctor.bimap (("record: balance failed: " <>) . show) balancedTx (balanceTx params [funding] [] (envOwner env) tx)
    -- the order of the ids of the reference inputs is part of what the scripts read: the record's id is ground to sort ahead of every other
    -- reference input, the place at which the change policy pays most for it
    balanced <- groundTx "the registry record" family (\txId -> all (TxIn txId (TxIx 0) <) others)
    txId <- submitSettling env "registry record placement" balanced
    utxo <- pollOutput (envProvider env) txId [0] (const True) >>= requireJust "the registry record did not settle"
    let datumBytes = BSL.length (serialize (eraProtVerLow @ConwayEra) (ledgerData datum))
    dbg
        ( "[#699] RECORD tx="
            <> show txId
            <> " lovelace="
            <> show (unCoin (snd utxo ^. coinTxOutL))
            <> " datum-cbor-bytes="
            <> show datumBytes
            <> " fields=(registry identity {state policy 28 B, name "
            <> show (BS.length (registryName (registryIdentity env)))
            <> " B}, state script hash 28 B, application policy 28 B, seed reference {tx id 32 B, index}, checkpoint policy 28 B)"
            <> " marker="
            <> show policy
            <> "."
            <> show recordMarkerName
            <> " output-cbor-bytes="
            <> show (BSL.length (serialize (eraProtVerLow @ConwayEra) (snd utxo)))
        )
    pure RegistryRecord{rrOutput = utxo, rrMarkerPolicy = policy, rrDatum = datum}

-- | The lookup spike: the script of the Aiken project of the spike, as a script the ledger runs.
data LookupSpike = LookupSpike
    { lsScript :: !(Script ConwayEra)
    , lsHash :: !ScriptHash
    , lsProgramBytes :: !Int
    }

-- | Load the spike from the blueprint the variable names, and register its credential (its publish handler accepts the registration).
loadLookupSpike :: CheckpointEnv -> IO LookupSpike
loadLookupSpike env = do
    path <- lookupEnv "KERI_RECORD_LOOKUP_BLUEPRINT" >>= maybe (fail "KERI_RECORD_LOOKUP_BLUEPRINT not set") pure
    blueprint <- loadBlueprint path >>= either fail pure
    program <- requireJust "the spike's blueprint has no record_lookup withdraw validator" (extractCompiledCodeExact "record_lookup.record_lookup.withdraw" blueprint)
    let spike = LookupSpike (scriptOfProgram program) (computeScriptHash program) (SBS.length program)
    _ <- registerObserverStakeCredential env (lsHash spike) (lsScript spike) Nothing "record_lookup"
    dbg ("[#699] SPIKE script-hash=" <> show (lsHash spike) <> " program-bytes=" <> show (lsProgramBytes spike))
    pure spike

-- | What the lookup adds to a transaction: a zero withdrawal of the spike's credential, asking for the record by its marker.
data LookupAddition = LookupAddition
    { laSpike :: !LookupSpike
    , laRecord :: !RegistryRecord
    , laScanAll :: !Bool
    }

lookupPurpose :: ConwayPlutusPurpose AsIx ConwayEra
lookupPurpose = ConwayRewarding (AsIx 0)

lookupRedeemer :: CheckpointEnv -> LookupAddition -> PLC.Data
lookupRedeemer env addition =
    PLC.Constr
        0
        [ PLC.B (policyBytes (rrMarkerPolicy (laRecord addition)))
        , PLC.B recordMarkerName
        , PLC.B (scriptHashBytes (envStateHash env))
        , PLC.B (policyBytes (applicationPolicy env))
        , PLC.Constr (if laScanAll addition then 1 else 0) []
        ]

{- | The library's transaction with one more reference input and, optionally, the lookup, balanced again: the change output
and the fee are removed and priced anew by the same balancer the library uses. Nothing else of the transaction changes.
-}
rebalanceWith ::
    CheckpointEnv ->
    Party ->
    MarginUnits ->
    [(TxIn, TxOut ConwayEra)] ->
    Maybe LookupAddition ->
    ConwayTx ->
    IO ConwayTx
rebalanceWith env party budgets extra addition built = do
    params <- withinSecs 30 "rebalance: query parameters" (queryProtocolParams (envProvider env))
    let body = built ^. bodyTxL
        outs = toList (body ^. outputsTxBodyL)
    spent <- Map.toList <$> withinSecs 30 "rebalance: query the inputs" (queryUTxOByTxIn (envProvider env) (body ^. inputsTxBodyL))
    references <- Map.toList <$> withinSecs 30 "rebalance: query the reference inputs" (queryUTxOByTxIn (envProvider env) (body ^. referenceInputsTxBodyL))
    unless (length spent == Set.size (body ^. inputsTxBodyL)) $ fail "rebalance: an input of the transaction is unknown to the node"
    let Redeemers original = built ^. witsTxL . rdmrsTxWitsL
        redeemers =
            Redeemers $
                maybe
                    original
                    (\a -> Map.insert lookupPurpose (ledgerData (lookupRedeemer env a), Map.findWithDefault scriptExUnits lookupPurpose budgets) original)
                    addition
        account spike = AccountAddress Testnet (AccountId (ScriptHashObj (lsHash spike)))
        template =
            built
                & bodyTxL . inputsTxBodyL .~ Set.empty
                & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList (take (length outs - 1) outs)
                & bodyTxL . feeTxBodyL .~ Coin 0
                & bodyTxL . referenceInputsTxBodyL .~ (body ^. referenceInputsTxBodyL <> Set.fromList (map fst extra))
                & bodyTxL . collateralReturnTxBodyL .~ SNothing
                & bodyTxL . totalCollateralTxBodyL .~ SNothing
                & bodyTxL . scriptIntegrityHashTxBodyL .~ computeScriptIntegrity (Set.singleton PlutusV3) params redeemers (TxDats mempty)
                & bodyTxL . withdrawalsTxBodyL
                    .~ maybe (body ^. withdrawalsTxBodyL) (\a -> Withdrawals (Map.singleton (account (laSpike a)) (Coin 0))) addition
                & witsTxL . rdmrsTxWitsL .~ redeemers
                & witsTxL . scriptTxWitsL %~ maybe id (\a -> Map.insert (lsHash (laSpike a)) (lsScript (laSpike a))) addition
    result <-
        either
            (fail . ("rebalance: the balancer refused: " <>) . show)
            pure
            (balanceTxWith params spent (CollateralUtxos []) (references <> extra) (partyAddr party) Nothing template)
    pure (balancedTx result)

-- | One measured transaction: the signed final body of a two-pass build, the units the node's evaluation gave it and the units it declares.
data Measured = Measured
    { mdSize :: !Int
    , mdFee :: !Integer
    , mdObserved :: !MarginUnits
    , mdDeclared :: !MarginUnits
    , mdReferenceBytes :: !Int
    , mdReferences :: ![TxIn]
    , mdLabels :: !(Map.Map (ConwayPlutusPurpose AsIx ConwayEra) String)
    }

-- | The script a redeemer runs, by its purpose in the transaction.
purposeScriptName :: CheckpointEnv -> ConwayTx -> ConwayPlutusPurpose AsIx ConwayEra -> String
purposeScriptName env tx purpose = case purpose of
    ConwaySpending _ -> "checkpoint validator (spend)"
    ConwayMinting (AsIx index) ->
        let MultiAsset minted = tx ^. bodyTxL . mintTxBodyL
            policy = Map.keys minted !! fromIntegral index
         in if policy == PolicyID (artifactScriptHash (attestationChange (envPolicies env)))
                then "change policy (mint)"
                else
                    if policy == PolicyID (artifactScriptHash (attestationFact (envPolicies env)))
                        then "fact policy (mint)"
                        else "mint of " <> show policy
    ConwayRewarding _ -> "record lookup (zero withdrawal)"
    other -> purposeName other

addUnits :: MarginUnits -> ExUnits
addUnits = foldr addExUnits (ExUnits 0 0) . Map.elems

{- | Build a transaction as a submission does, without submitting: a discovery pass at the default budgets, the units the node
evaluates, the final pass declaring them with the repository's margin, and the final body signed and evaluated again.
-}
measureTwoPass ::
    CheckpointEnv ->
    Party ->
    String ->
    (MarginUnits -> IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))) ->
    IO (Either String Measured)
measureTwoPass env party label build = do
    outcome <- try @SomeException $ do
        (discovery, expected) <- withinSecs 90 (label <> ": build discovery binding") (build Map.empty)
        discoveryObserved <- withinSecs 120 (label <> ": evaluate discovery binding") (evaluateTx (envProvider env) (addKeyWitness (partyKey party) discovery))
        discoveryUnits <- requireExactAllRight (label <> ": discovery") expected discoveryObserved
        let finalBudgets = Map.map deterministicMargin discoveryUnits
        (final, finalExpected) <- withinSecs 90 (label <> ": rebuild final binding") (build finalBudgets)
        unless (finalExpected == expected) $ fail (label <> ": final purpose set changed after budget binding")
        let signed = addKeyWitness (partyKey party) final
            bytes = serialize (eraProtVerLow @ConwayEra) signed
        finalObserved <- withinSecs 120 (label <> ": evaluate final binding") (evaluateTx (envProvider env) signed)
        finalUnits <- requireExactAllRight (label <> ": final") expected finalObserved
        references <-
            Map.toList <$> withinSecs 30 (label <> ": query the reference inputs") (queryUTxOByTxIn (envProvider env) (final ^. bodyTxL . referenceInputsTxBodyL))
        pure
            Measured
                { mdSize = fromIntegral (BSL.length bytes)
                , mdFee = unCoin (final ^. bodyTxL . feeTxBodyL)
                , mdObserved = finalUnits
                , mdDeclared = finalBudgets
                , mdReferenceBytes = refScriptsSize (final ^. bodyTxL . referenceInputsTxBodyL) references
                , mdReferences = Set.toAscList (final ^. bodyTxL . referenceInputsTxBodyL)
                , mdLabels = Map.fromSet (purposeScriptName env final) expected
                }
    pure (Bifunctor.first (\failure -> label <> ": " <> show failure) outcome)

-- | The limits a margin is taken against, as the node states them.
data MarginLimits = MarginLimits
    { mlSize :: !Integer
    , mlMemory :: !Integer
    , mlSteps :: !Integer
    , mlReferenceBytes :: !Integer
    }

readMarginLimits :: CheckpointEnv -> IO MarginLimits
readMarginLimits env = do
    params <- withinSecs 30 "limits: query parameters" (queryProtocolParams (envProvider env))
    let ExUnits memory steps = params ^. ppMaxTxExUnitsL
        limits =
            MarginLimits
                { mlSize = fromIntegral (params ^. ppMaxTxSizeL)
                , mlMemory = toInteger memory
                , mlSteps = toInteger steps
                , mlReferenceBytes = fromIntegral (params ^. ppMaxRefScriptSizePerTxG)
                }
    dbg
        ( "[#699] LIMITS devnet (read from the node): max-tx-size="
            <> show (mlSize limits)
            <> " max-tx-ex-units=("
            <> show (mlMemory limits)
            <> ","
            <> show (mlSteps limits)
            <> ") max-reference-script-bytes-per-tx="
            <> show (mlReferenceBytes limits)
        )
    pure limits

-- | A row of the margins table: what a variant of a transaction uses and what is left of each limit.
reportMargin :: MarginLimits -> String -> String -> Int -> Int -> ExUnits -> ExUnits -> IO ()
reportMargin limits name variant size referenceBytes observed declared =
    dbg
        ( "[#699] TABLE | "
            <> name
            <> " | "
            <> variant
            <> " | size "
            <> show size
            <> " (left "
            <> show (mlSize limits - toInteger size)
            <> ") | evaluated memory "
            <> show (exMemory observed)
            <> " (left "
            <> show (mlMemory limits - exMemory observed)
            <> ") steps "
            <> show (exSteps observed)
            <> " (left "
            <> show (mlSteps limits - exSteps observed)
            <> ") | declared memory "
            <> show (exMemory declared)
            <> " (left "
            <> show (mlMemory limits - exMemory declared)
            <> ") steps "
            <> show (exSteps declared)
            <> " (left "
            <> show (mlSteps limits - exSteps declared)
            <> ") | reference script bytes "
            <> show referenceBytes
            <> " (left "
            <> show (mlReferenceBytes limits - toInteger referenceBytes)
            <> ")"
        )

exMemory, exSteps :: ExUnits -> Integer
exMemory (ExUnits memory _) = toInteger memory
exSteps (ExUnits _ steps) = toInteger steps

-- | The redeemers of a measured transaction, one line each.
reportRedeemers :: String -> String -> Measured -> IO ()
reportRedeemers name variant measured =
    forM_ (Map.toList (mdObserved measured)) $ \(purpose, observed) ->
        dbg
            ( "[#699] REDEEMER | "
                <> name
                <> " | "
                <> variant
                <> " | "
                <> Map.findWithDefault (show purpose) purpose (mdLabels measured)
                <> " | evaluated "
                <> showUnits observed
                <> " | declared "
                <> maybe "none" showUnits (Map.lookup purpose (mdDeclared measured))
            )

showUnits :: ExUnits -> String
showUnits (ExUnits memory steps) = "memory " <> show memory <> " steps " <> show steps

{- | The measurement of one move (a rotation or a freeze) of the attested generation: today, with the record as one more reference input,
with the record and the lookup (early exit, and scanning the whole list), and the estimate of the generic shape: today and the record, with
the lookup once for each of the checkpoint validator and the change policy.
-}
measureMargins ::
    CheckpointEnv ->
    Party ->
    Party ->
    String ->
    RegistryRecord ->
    LookupSpike ->
    (Party -> MarginBuild) ->
    IO (Maybe ([(String, MarginBuild, Measured)], ExUnits))
measureMargins env payer otherSide name record spike buildFor = do
    limits <- readMarginLimits env
    let build = buildFor payer
    -- the control of the re-balancing: with nothing added it gives back the very bytes the library built
    (library, _) <- withinSecs 90 (name <> ": build the control") (build Map.empty)
    again <- rebalanceWith env payer Map.empty [] Nothing library
    let bytesOf = serialize (eraProtVerLow @ConwayEra)
    unless (bytesOf again == bytesOf library) $
        fail (name <> ": CONTROL FAILED: re-balancing the library's transaction without the record does not reproduce it (" <> show (BSL.length (bytesOf library), BSL.length (bytesOf again)) <> " bytes)")
    dbg ("[#699] CONTROL " <> name <> ": re-balancing the library's transaction with nothing added reproduces it byte for byte (" <> show (BSL.length (bytesOf library)) <> " bytes unsigned)")
    let withRecord party budgets = do
            (tx, expected) <- buildFor party budgets
            tx' <- rebalanceWith env party budgets [rrOutput record] Nothing tx
            pure (tx', expected)
        withLookup scanAll party budgets = do
            (tx, expected) <- buildFor party budgets
            tx' <- rebalanceWith env party budgets [rrOutput record] (Just (LookupAddition spike record scanAll)) tx
            pure (tx', Set.insert lookupPurpose expected)
        -- the variants of the table, and the one that stops at the record, whose cost depends on the place of the record and is a note beside it
        variants =
            [ ("today", True, buildFor payer)
            , ("record input", True, withRecord payer)
            , ("record input and lookup, whole list", True, withLookup True payer)
            , ("record input and lookup, early exit", False, withLookup False payer)
            ]
    measured <- forM variants $ \(variant, inTable, builder) -> do
        result <- measureTwoPass env payer (name <> " / " <> variant) builder
        case result of
            Left failure -> dbg ("[#699] FAILED " <> name <> " | " <> variant <> " | " <> failure) >> pure Nothing
            Right m -> do
                dbg
                    ( "[#699] MEASURED | "
                        <> name
                        <> " | "
                        <> variant
                        <> " | size "
                        <> show (mdSize m)
                        <> " | fee "
                        <> show (mdFee m)
                        <> " | reference inputs "
                        <> show (length (mdReferences m))
                        <> " "
                        <> show (mdReferences m)
                        <> " | purposes "
                        <> show (Map.elems (mdLabels m))
                    )
                if inTable
                    then do
                        reportRedeemers name variant m
                        reportMargin limits name variant (mdSize m) (mdReferenceBytes m) (addUnits (mdObserved m)) (addUnits (mdDeclared m))
                    else dbg ("[#699] NOTE " <> name <> " | " <> variant <> " (outside the table: the cost depends on the place of the record in the list) | lookup " <> showUnits (Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved m)))
                pure (Just m)
    case measured of
        [Just today, Just withInput, Just whole, Just early] -> do
            -- the generic shape: the record input as measured, and the lookup once for each script that would read the record
            let lookupUnits m = Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved m)
                (estimated, declaredEstimate) = genericEstimate withInput whole
            reportMargin limits name "generic shape estimate (record input and two lookups, each scanning the whole list)" (mdSize withInput) (mdReferenceBytes withInput + 2 * lsProgramBytes spike) (addUnits estimated) (addUnits declaredEstimate)
            dbg ("[#699] LOOKUP " <> name <> " | whole list " <> showUnits (lookupUnits whole) <> " | early exit, run-dependent and outside the table " <> showUnits (lookupUnits early))
            let generic = addUnits declaredEstimate
                base = addUnits (mdDeclared today)
                delta = ExUnits (fromInteger (exMemory generic - exMemory base)) (fromInteger (exSteps generic - exSteps base))
            dbg ("[#699] GENERIC-DELTA " <> name <> " | the declared units the generic shape adds to today, lookup scanning the whole list: " <> showUnits delta)
            -- the other order of the inputs, a note beside the table: the payer's output sorting on the other side of the checkpoint
            forM_ [("today", buildFor otherSide), ("record input", withRecord otherSide)] $ \(variant, builder) -> do
                other <- measureTwoPass env otherSide (name <> " / " <> variant <> " / the payer's output sorts the other side") builder
                dbg
                    ( "[#699] ORDER-NOTE "
                        <> name
                        <> " | "
                        <> variant
                        <> " | the payer's output sorts on the other side of the checkpoint: "
                        <> either id (\m -> "size " <> show (mdSize m) <> ", evaluated " <> showUnits (addUnits (mdObserved m)) <> ", declared " <> showUnits (addUnits (mdDeclared m))) other
                    )
            pure (Just ([("today", build, today), ("record input", withRecord payer, withInput), ("record input and lookup, early exit", withLookup False payer, early), ("record input and lookup, whole list", withLookup True payer, whole)], delta))
        _ -> pure Nothing

type MarginBuild = MarginUnits -> IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))

{- | The units of the generic shape for one run of the lookup: the units of the transaction with the record input, and the lookup's units
added once to each script that would read the record (the checkpoint validator and the change policy), the observed units and the units
declared with the submission's margin.
-}
genericEstimate :: Measured -> Measured -> (MarginUnits, MarginUnits)
genericEstimate withInput lookupRun = (observed, Map.map deterministicMargin observed)
  where
    lookupUnits = Map.findWithDefault (ExUnits 0 0) lookupPurpose (mdObserved lookupRun)
    readsRecord purpose = Map.findWithDefault "" purpose (mdLabels withInput) `elem` ["checkpoint validator (spend)", "change policy (mint)"]
    observed =
        Map.mapWithKey
            (\purpose units -> if readsRecord purpose then addExUnits units lookupUnits else units)
            (mdObserved withInput)

{- | The joint-witness story the product's route reads: a keripy export of an inception with five witnesses and two later rotations.
Its bytes are what the advance command is given.
-}
loadProtectedStory :: IO (ByteString, InceptionExport)
loadProtectedStory = do
    path <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
    bytes <- BS.readFile path
    opening <- either fail pure (parseInceptionExport bytes)
    pure (bytes, opening)

{- | The move of the product's route over a live checkpoint of a protected registry: the writer events the chain carries for it, the
export, and the registry's bound of equivocating witnesses give the rotation and the joint witness receipts of the move.
-}
planProtectedMove ::
    CheckpointEnv -> ByteString -> [ByteString] -> CheckpointInput -> IO (Tx.CheckpointMove, RotationExport)
planProtectedMove env export writer input =
    either (fail . ("the product's plan of the move refuses: " <>) . show) pure $
        planAdvanceFor (registryMaxEquivocators (envTerms env)) export writer (envOwner env) (checkpointUtxo input)

-- | The two moves of a protected registry's checkpoint: a rotation and a freeze.
data ProtectedKind = ProtectedAdvance | ProtectedFreeze

{- | The transaction of a move of a protected registry, built as the product builds it: the checkpoint, fact and change scripts and the
authenticated configuration of the registry by reference, and the joint change redeemer carrying the outgoing receipts.
-}
buildProtectedMoveTx ::
    CheckpointEnv ->
    Party ->
    (TxIn, TxOut ConwayEra) ->
    MoveReferences ->
    ProtectedKind ->
    Tx.CheckpointMove ->
    MarginUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildProtectedMoveTx env party checkpointRef references kind move budgets = do
    params <- withinSecs 30 "query the move's protocol parameters" (queryProtocolParams (envProvider env))
    payer <- payerOf env party
    configuration <- requireJust "the registry holds no configuration record" (envConfiguration env)
    let attested =
            Tx.AttestedReferences
                { Tx.attestedCheckpointScript = checkpointRef
                , Tx.attestedFactScript = mrFact references
                , Tx.attestedConfiguration = Just configuration
                , Tx.attestedChangeScript = mrChange references
                , Tx.attestedClaimScript = Nothing
                }
    either (fail . show) pure $ case kind of
        ProtectedAdvance -> Tx.advanceAttested params (deploymentOf env) attested payer move Keep budgets
        ProtectedFreeze -> Tx.freezeAttested params (deploymentOf env) attested payer move budgets

-- | The five witnesses of the synthetic protected identity.
syntheticWitnessSigners :: Word8 -> [SignKeyDSIGN Ed25519DSIGN]
syntheticWitnessSigners identity = [mkSignKey (BS.replicate 32 (0x10 + 8 * identity + k)) | k <- [0 .. 4]]

-- | A witness as KERI writes it: the basic prefix, the same 44 characters as a controller key under another code.
witnessText :: SignKeyDSIGN Ed25519DSIGN -> ByteString
witnessText signer = "B" <> BS.drop 1 (qb64Verkey (publicKeyOf signer))

{- | The synthetic inception of 'syntheticInception' under five witnesses that all receipt it (a tally of five), the shape of the joint
witness story.
-}
protectedSyntheticInception :: Word8 -> Int -> InceptionExport
protectedSyntheticInception identity digits =
    either (error . ("the synthetic protected inception is refused by the importer: " <>)) id (inceptionFromEvent raw (indexedSignaturesOver raw current) (indexedSignaturesOver raw witnesses))
  where
    (current, next) = syntheticSigners identity
    witnesses = syntheticWitnessSigners identity
    nextDigests = [blake3Hash (qb64Verkey (publicKeyOf signer)) | signer <- next]
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"icp\",\"d\":\""
            , said
            , "\",\"i\":\""
            , said
            , "\",\"s\":\"0\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) current)
            , ",\"nt\":\"2\",\"n\":"
            , listJson (map qb64Aid nextDigests)
            , ",\"bt\":\"5\",\"b\":"
            , listJson (map witnessText witnesses)
            , ",\"c\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

{- | The synthetic rotation of 'syntheticRotation' over the witnessed inception: the five witnesses receipt it, as new witnesses of
the successor and as the outgoing witnesses of the joint evidence. Its evidence, its successor key state and its outgoing receipts.
-}
protectedSyntheticRotation :: Word8 -> Int -> InceptionExport -> (AdvanceEvidence, KeyStateView, [(Int, ByteString)])
protectedSyntheticRotation identity digits inception =
    ( AdvanceEvidence raw [] [] (indexedSignaturesOver raw next) receipts
    , (inceptionDatum inception)
        { cdCurKeys = map publicKeyOf next
        , cdCurThreshold = syntheticThreshold digits
        , cdNextKeys = []
        , cdNextThreshold = Unweighted 0
        , cdSeq = 1
        , cdNativeSn = 1
        }
    , receipts
    )
  where
    (_, next) = syntheticSigners identity
    receipts = indexedSignaturesOver raw (syntheticWitnessSigners identity)
    aidText = Text.encodeUtf8 (inceptionAid inception)
    body said eventSize =
        BS.concat
            [ "{\"v\":\"KERI10JSON"
            , hex6 eventSize
            , "_\",\"t\":\"rot\",\"d\":\""
            , said
            , "\",\"i\":\""
            , aidText
            , "\",\"s\":\"1\",\"p\":\""
            , aidText
            , "\",\"kt\":"
            , syntheticThresholdText digits
            , ",\"k\":"
            , listJson (map (qb64Verkey . publicKeyOf) next)
            , ",\"nt\":\"0\",\"n\":[],\"bt\":\"5\",\"br\":[],\"ba\":[],\"a\":[]}"
            ]
    blankSaid = B8.replicate 44 '#'
    size = BS.length (body blankSaid 0)
    raw = body (qb64Aid (blake3Hash (body blankSaid size))) size

-- | The reference inputs a move reads today: the three published scripts and the registry's configuration record.
moveReferenceIds :: CheckpointEnv -> (TxIn, TxOut ConwayEra) -> MoveReferences -> [TxIn]
moveReferenceIds env checkpointRef references =
    [fst checkpointRef, fst (mrFact references), fst (mrChange references)] <> map fst (maybe [] pure (envConfiguration env))

{- | What a measurement of a move places on the devnet before the move is built, so that the transactions' ids, which the scripts read, are in an
order fixed by construction: the registry record, whose id sorts ahead of every reference input of the move, and two payers whose single output
sorts before (the order in which the scripts cost most, which the table is measured with) and after (a note beside it) the checkpoint the move spends.
-}
prepareMeasurement :: CheckpointEnv -> [TxIn] -> TxIn -> IO (RegistryRecord, LookupSpike, Party, Party)
prepareMeasurement env referenceIds spent = do
    record <- placeRegistryRecord env referenceIds
    spike <- loadLookupSpike env
    let before = measurementParty 0xA1
        after = measurementParty 0xA2
    fundMeasurementPayer env "payer before the checkpoint" before spent LT
    fundMeasurementPayer env "payer after the checkpoint" after spent GT
    pure (record, spike, before, after)

-- | The rotation of the joint witness story, measured on its own devnet with a protected registry.
referenceInputMarginsRotationFixture :: CheckpointEnv -> IO ()
referenceInputMarginsRotationFixture env = do
    (bytes, opening) <- loadProtectedStory
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env opening
    references <- requireMoveReferences env
    (move, rotation) <- planProtectedMove env bytes [reEventBytes (inceptionEvidence opening)] registered
    let builder party = buildProtectedMoveTx env party checkpointRef references ProtectedAdvance move
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo registered))
    measured <- measureMargins env payer otherSide "rotation (story fixture)" record spike builder
    submitMeasuredShape env payer "rotation (story fixture)" measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env (rotationDatum rotation))

{- | The freeze of the joint witness story, measured on its own devnet with a protected registry: the first rotation is advanced (the
premium leaves the pool, which drops below it), then the second rotation of the export is presented as a freeze.
-}
referenceInputMarginsFreeze :: CheckpointEnv -> IO ()
referenceInputMarginsFreeze env = do
    (bytes, opening) <- loadProtectedStory
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env opening
    references <- requireMoveReferences env
    let opened = [reEventBytes (inceptionEvidence opening)]
    (firstMove, firstRotation) <- planProtectedMove env bytes opened registered
    firstTxId <- submitTwoPassWith env "Freeze setup Advance" (buildProtectedMoveTx env (ownerParty env) checkpointRef references ProtectedAdvance firstMove)
    firstUtxo <-
        pollOutput (envProvider env) firstTxId [0, 1] (holdsCheckpointToken env (rotationDatum firstRotation))
            >>= requireJust "Freeze setup Advance did not settle"
    advanced <- settledAdvance env "Freeze setup Advance" registered (rotationDatum firstRotation) firstTxId firstUtxo
    (_, secondRotation) <- planProtectedMove env bytes (opened <> [aeEventBytes (rotationEvidence firstRotation)]) advanced
    frozen <- requireJust "the advanced checkpoint cannot be frozen" (frozenLive (checkpointFacts advanced))
    let rotated = rotationDatum secondRotation
        evidence = (rotationEvidence secondRotation){aeCtrlSigs = rotationEventSignatures secondRotation}
        move =
            Tx.CheckpointMove
                { Tx.moveSpent = checkpointUtxo advanced
                , Tx.moveSuccessor = asPlcData (V2 frozen)
                , Tx.movePayload =
                    freezeEvidenceData
                        FreezeEvidence{feRotatedKeys = keyMaterialOf rotated, feRotatedSn = cdNativeSn rotated, feRotation = evidence}
                , Tx.moveOutgoingReceipts = rotationOutgoingReceipts secondRotation
                , Tx.movePayee = envOwner env
                }
        builder party = buildProtectedMoveTx env party checkpointRef references ProtectedFreeze move
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo advanced))
    measured <- measureMargins env payer otherSide "freeze (story fixture)" record spike builder
    submitMeasuredShape env payer "freeze (story fixture)" measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env rotated)

-- | The denominator digits of the rotation the table is measured at: it fits today, with the margin a submission declares, in every run of this measurement seen.
largestRotationDigits :: Int
largestRotationDigits = 487

{- | The rotation of 'largestRotationDigits' denominator digits over an inception under five witnesses that all receipt it, the shape of the
joint witness story, measured in every variant. The digits are fixed by the command. The sweep that follows is a note: the largest rotation that
fits at the submission's margin depends on the order of the transaction ids of the run, so the boundary it finds is labelled run-dependent.
-}
referenceInputMarginsRotationLargest :: CheckpointEnv -> IO ()
referenceInputMarginsRotationLargest env = do
    params <- withinSecs 30 "query the transaction limits" (queryProtocolParams (envProvider env))
    rotationIdentity <- maybe 0 read <$> lookupEnv "KERI_SYNTH_IDENTITY"
    let ExUnits limitMemory limitSteps = params ^. ppMaxTxExUnitsL
        rotationBase = protectedSyntheticInception rotationIdentity 1
        rotationDigits = largestSyntheticDigits (aeEventBytes (let (e, _, _) = protectedSyntheticRotation rotationIdentity 1 rotationBase in e))
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env rotationBase
    references <- requireMoveReferences env
    let moveAt digits = do
            let (evidence, successor, receipts) = protectedSyntheticRotation rotationIdentity digits rotationBase
            successorFacts <- requireJust "the synthetic rotation is not an advance of the live checkpoint" (rotatedLive (checkpointFacts registered) successor)
            pure
                ( successor
                , Tx.CheckpointMove
                    { Tx.moveSpent = checkpointUtxo registered
                    , Tx.moveSuccessor = asPlcData (V2 successorFacts)
                    , Tx.movePayload = advanceEvidenceData evidence
                    , Tx.moveOutgoingReceipts = receipts
                    , Tx.movePayee = envOwner env
                    }
                )
        buildAt digits party budgets = do
            (_, move) <- moveAt digits
            buildProtectedMoveTx env party checkpointRef references ProtectedAdvance move budgets
    (record, spike, payer, otherSide) <- prepareMeasurement env (moveReferenceIds env checkpointRef references) (fst (checkpointUtxo registered))
    unless (largestRotationDigits <= rotationDigits) $ fail "the fixed digit count is above the largest the event cap admits"
    -- the note: where the boundary of this run lies, at the submission's margin, judged on the final body of a submission
    let finalBody digits = do
            outcome <- measureTwoPass env payer ("the rotation of " <> show digits <> " digits as a submission builds it") (buildAt digits payer)
            let ExUnits declaredMemory declaredSteps = either (const (ExUnits (limitMemory + 1) (limitSteps + 1))) (addUnits . mdDeclared) outcome
            pure (declaredMemory <= limitMemory && declaredSteps <= limitSteps, ExUnits declaredMemory declaredSteps)
    swept <- traverse (\d -> (,) d <$> finalBody d) [455 .. min 495 rotationDigits]
    dbg
        ( "[#699] SWEEP-NOTE (run-dependent, outside the table) the largest rotation that fits at the submission's margin in this run: "
            <> show (maximum (0 : [d | (d, (True, _)) <- swept]))
            <> " digits; the rotation the table is measured at has "
            <> show largestRotationDigits
            <> "; the product states a limit of "
            <> show rotationDenominatorLimit
        )
    (successor, _) <- moveAt largestRotationDigits
    let name = "rotation (" <> show largestRotationDigits <> " digits)"
    measured <- measureMargins env payer otherSide name record spike (buildAt largestRotationDigits)
    -- the generic shape's boundary of this run, derived from the sweep and the units the generic shape was measured to add; not an evaluated transaction
    forM_ measured $ \(_, ExUnits addMemory addSteps) ->
        dbg
            ( "[#699] SWEEP-NOTE (run-dependent, outside the table, derived and not evaluated) the largest rotation of the sweep that fits once the generic shape's addition is counted: "
                <> show (maximum (0 : [d | (d, (_, ExUnits m s)) <- swept, toInteger m + toInteger addMemory <= toInteger limitMemory, toInteger s + toInteger addSteps <= toInteger limitSteps]))
                <> " digits"
            )
    submitMeasuredShape env payer name measured $ \txId ->
        pollOutput (envProvider env) txId [0, 1] (holdsCheckpointToken env successor)

{- | Submit the most loaded variant whose size and declared units fit the node's limits (the record input and the lookup scanning the whole
list when they fit), so that the transaction is one the node accepts, and read its successor back.
-}
submitMeasuredShape ::
    CheckpointEnv ->
    Party ->
    String ->
    Maybe ([(String, MarginBuild, Measured)], ExUnits) ->
    (TxId -> IO (Maybe (TxIn, TxOut ConwayEra))) ->
    IO ()
submitMeasuredShape env payer name measured settled = case measured of
    Just (variants, _) -> do
        limits <- readMarginLimits env
        let fits (_, _, m) =
                let declared = addUnits (mdDeclared m)
                 in toInteger (mdSize m) <= mlSize limits && exMemory declared <= mlMemory limits && exSteps declared <= mlSteps limits
        case reverse (filter fits variants) of
            [] -> dbg ("[#699] SUBMIT " <> name <> ": nothing submitted, no variant fits the limits")
            (label, builder, _) : _ -> do
                dbg ("[#699] SUBMIT " <> name <> ": submitting the most loaded variant that fits the limits: " <> label)
                txId <- submitTwoPassBy payer env (name <> " / " <> label) builder
                _ <- settled txId >>= requireJust (name <> ": the successor did not settle")
                dbg ("[#699] SUBMIT " <> name <> ": the node accepted the transaction (" <> label <> "), tx " <> show txId)
    Nothing -> dbg ("[#699] SUBMIT " <> name <> ": nothing submitted, a variant was not measured")
