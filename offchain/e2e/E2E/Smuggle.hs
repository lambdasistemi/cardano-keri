{-# LANGUAGE DataKinds #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE PatternSynonyms #-}

{- |
Module      : E2E.Smuggle
Description : Add to a built transaction what no protocol step asks for

Off unless @KERI_E2E_SMUGGLE=1@. When on, a transaction the harness built for a
protocol step also pays a stranger out of the payer's change, mints a unit under
a policy that is no deployment script, leaves a reference script on the
stranger's output, parks lovelace at a foreign script and, once such a parked
output exists, spends it. Whether the deployed scripts accept the result is what
the run records.
-}
module E2E.Smuggle (
    smuggling,
    smuggledBuild,
    smuggleTx,
    smuggleAccepted,
) where

import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Tx (txIdTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralReturnTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
    totalCollateralTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.Api.Tx.Wits (datsTxWitsL, rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (Script, bodyTxL, fromNativeScript, hashScript)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits)
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.Shelley.Scripts (pattern RequireAllOf)
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.E2E.Setup (keyHashFromSignKey, mkSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Tx.Balance (computeScriptIntegrity)
import Control.Concurrent (threadDelay)
import Control.Monad (when)
import Data.ByteString qualified as BS
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (sortOn)
import Data.Map.Strict qualified as Map
import Data.Ord (Down (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Lens.Micro ((%~), (&), (.~), (^.))
import System.Environment (lookupEnv)
import System.IO (hFlush, hPutStrLn, stderr)

type Purpose = ConwayPlutusPurpose AsIx ConwayEra

smuggling :: IO Bool
smuggling = (== Just "1") <$> lookupEnv "KERI_E2E_SMUGGLE"

foreignScript :: Script ConwayEra
foreignScript = fromNativeScript (RequireAllOf mempty)

foreignPolicy :: PolicyID
foreignPolicy = PolicyID (hashScript @ConwayEra foreignScript)

foreignAddress :: Addr
foreignAddress = Addr Testnet (ScriptHashObj (hashScript @ConwayEra foreignScript)) StakeRefNull

strangerAddress :: Addr
strangerAddress = Addr Testnet (KeyHashObj (keyHashFromSignKey (mkSignKey (BS.replicate 32 0x5a)))) StakeRefNull

strangerPays, parked, extraFee, extraCollateral :: Integer
strangerPays = 5_000_000
parked = 2_000_000
extraFee = 400_000
extraCollateral = 600_000

say :: String -> IO ()
say line = hPutStrLn stderr ("SMUGGLE " <> line) >> hFlush stderr

-- | What the edit needs from the chain: the parameters and a parked foreign output, if one exists.
extras :: Provider IO -> IO (Maybe (TxIn, TxOut ConwayEra))
extras provider = do
    held <- queryUTxOs provider foreignAddress
    pure $ case sortOn (Down . (^. coinTxOutL) . snd) held of
        [] -> Nothing
        (first : _) -> Just first

{- | The edit, with the purposes of the built transaction renumbered to those of the edited one, and back. The outputs keep their
positions; the new ones follow them.
-}
edit ::
    Provider IO ->
    Addr ->
    Maybe (TxIn, TxOut ConwayEra) ->
    ConwayTx ->
    IO (ConwayTx, Purpose -> Purpose, Purpose -> Purpose)
edit provider payer spent tx = do
    params <- queryProtocolParams provider
    let body = tx ^. bodyTxL
        outputs = foldr (:) [] (body ^. outputsTxBodyL)
        coinOf out = let Coin c = out ^. coinTxOutL in c
        mine = [(coinOf out, i) | (i, out) <- zip [0 :: Int ..] outputs, out ^. addrTxOutL == payer]
    changeIndex <- case sortOn (Down . fst) mine of
        ((_, i) : _) -> pure i
        [] -> fail "smuggle: the transaction has no output to the payer"
    let gained = maybe 0 (coinOf . snd) spent
        kept i out
            | i == changeIndex = out & coinTxOutL .~ Coin (coinOf out + gained - strangerPays - parked - extraFee)
            | otherwise = out
        unit = MultiAsset (Map.singleton foreignPolicy (Map.singleton (AssetName "smuggled") 1))
        stranger =
            mkBasicTxOut strangerAddress (MaryValue (Coin strangerPays) unit)
                & referenceScriptTxOutL .~ SJust foreignScript
        park = mkBasicTxOut foreignAddress (MaryValue (Coin parked) mempty)
        outputs' = StrictSeq.fromList (zipWith kept [0 ..] outputs <> [stranger, park])
        inputs = body ^. inputsTxBodyL
        inputs' = maybe inputs (\(ref, _) -> Set.insert ref inputs) spent
        MultiAsset minted = body ^. mintTxBodyL
        mint' = body ^. mintTxBodyL <> unit
        MultiAsset minted' = mint'
        forward = \case
            ConwayMinting (AsIx i) ->
                ConwayMinting (AsIx (fromIntegral (Map.findIndex (fst (Map.elemAt (fromIntegral i) minted)) minted')))
            ConwaySpending (AsIx i) ->
                ConwaySpending (AsIx (fromIntegral (Set.findIndex (Set.elemAt (fromIntegral i) inputs) inputs')))
            other -> other
        backward = \case
            ConwayMinting (AsIx i) ->
                ConwayMinting (AsIx (fromIntegral (Map.findIndex (fst (Map.elemAt (fromIntegral i) minted')) minted)))
            ConwaySpending (AsIx i) ->
                ConwaySpending (AsIx (fromIntegral (Set.findIndex (Set.elemAt (fromIntegral i) inputs') inputs)))
            other -> other
        Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL
        redeemers' = Redeemers (Map.mapKeys forward redeemers)
        integrity
            | Map.null redeemers = body ^. scriptIntegrityHashTxBodyL
            | otherwise =
                computeScriptIntegrity (Set.singleton PlutusV3) params redeemers' (tx ^. witsTxL . datsTxWitsL)
        Coin fee = body ^. feeTxBodyL
        returned = case body ^. collateralReturnTxBodyL of
            SJust out -> SJust (out & coinTxOutL .~ Coin (coinOf out - extraCollateral))
            SNothing -> SNothing
        total = case body ^. totalCollateralTxBodyL of
            SJust (Coin c) -> SJust (Coin (c + extraCollateral))
            SNothing -> SNothing
        edited =
            tx
                & bodyTxL . outputsTxBodyL .~ outputs'
                & bodyTxL . inputsTxBodyL .~ inputs'
                & bodyTxL . mintTxBodyL .~ mint'
                & bodyTxL . feeTxBodyL .~ Coin (fee + extraFee)
                & bodyTxL . collateralReturnTxBodyL .~ returned
                & bodyTxL . totalCollateralTxBodyL .~ total
                & bodyTxL . scriptIntegrityHashTxBodyL .~ integrity
                & witsTxL . rdmrsTxWitsL .~ redeemers'
                & witsTxL . scriptTxWitsL %~ Map.insert (hashScript @ConwayEra foreignScript) foreignScript
    pure (edited, forward, backward)

describeExtras :: String -> Maybe (TxIn, TxOut ConwayEra) -> String
describeExtras label spent =
    label
        <> ": adding a payment to a stranger, a foreign mint, a reference script, a foreign script output"
        <> maybe "" (\(ref, _) -> ", a foreign script spend of " <> show ref) spent

-- | A two-pass build with the extras added to what it builds; the budgets and the purposes follow the renumbering.
smuggledBuild ::
    Provider IO ->
    Addr ->
    String ->
    (Map.Map Purpose ExUnits -> IO (ConwayTx, Set.Set Purpose)) ->
    IO (Map.Map Purpose ExUnits -> IO (ConwayTx, Set.Set Purpose))
smuggledBuild provider payer label build = do
    on <- smuggling
    if not on
        then pure build
        else do
            spent <- extras provider
            say (describeExtras label spent)
            unmapping <- newIORef id
            pure $ \budgets -> do
                backward <- readIORef unmapping
                (tx, expected) <- build (Map.mapKeys backward budgets)
                (edited, forward, backward') <- edit provider payer spent tx
                writeIORef unmapping backward'
                pure (edited, Set.map forward expected)

-- | The same for a transaction built in one pass.
smuggleTx :: Provider IO -> Addr -> String -> ConwayTx -> IO ConwayTx
smuggleTx provider payer label tx = do
    on <- smuggling
    if not on
        then pure tx
        else do
            spent <- extras provider
            say (describeExtras label spent)
            (edited, _, _) <- edit provider payer spent tx
            pure edited

{- | Record that the node took the edited transaction, then read the output it paid the stranger back from the chain. Nothing
spends that output, so finding it shows the transaction is in the ledger.
-}
smuggleAccepted :: Provider IO -> String -> ConwayTx -> IO ()
smuggleAccepted provider label tx = do
    on <- smuggling
    when on $ do
        say (label <> ": ACCEPTED " <> show (txIdTx tx))
        let outputs = length (foldr (:) [] (tx ^. bodyTxL . outputsTxBodyL))
            stranger = TxIn (txIdTx tx) (TxIx (fromIntegral (outputs - 2)))
            readBack :: Int -> IO ()
            readBack remaining = do
                found <- queryUTxOByTxIn provider (Set.singleton stranger)
                if not (Map.null found)
                    then say (label <> ": READ BACK " <> show (txIdTx tx))
                    else do
                        when (remaining <= 0) $ fail ("smuggle: " <> label <> " was not read back from the chain")
                        threadDelay 1_000_000
                        readBack (remaining - 1)
        readBack 90
