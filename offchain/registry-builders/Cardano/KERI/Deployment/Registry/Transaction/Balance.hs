{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Balance
Description : Budgets, redeemer maps, funding selection and balancing

What every builder shares to turn a plan into a balanced transaction: the execution-unit budgets, the
redeemer map, the choice of the outputs that fund and collateralise a transaction, and the balancing
under the ledger's minimum fee.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Balance (
    scriptExUnits,
    hashProofExUnits,
    hashProofBurnExUnits,
    hashProofBurnRedeemer,
    redeemerMap,
    purposeSet,
    tokenValue,
    mintingIndex,
    coinOf,
    assetsOf,
    isFundable,
    isPlainFunding,
    Funding (..),
    spendingSets,
    fundings,
    firstSuccess,
    firstFunded,
    balanced,
    withinSize,
    withinOutputRules,
) where

import Cardano.KERI.AID.Checkpoint.Wire (hashProofBurnData)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    FundingRules (..),
    RegistryTransactionError (..),
    repaymentNamedBy,
 )
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Rules (AlonzoUtxoPredFailure (..), validateOutputTooBigUTxO)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (collateralInputsTxBodyL, collateralReturnTxBodyL, mintTxBodyL, outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    addrTxOutL,
    coinTxOutL,
    datumTxOutL,
    getMinCoinTxOut,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.BaseTypes (StrictMaybe (SNothing))
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.PParams (ppMaxRefScriptSizePerTxG)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.UTxO (txNonDistinctRefScriptsSize)
import Cardano.Ledger.Core (PParams, ppMaxTxSizeL, sizeTxF)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
    PolicyID (..),
    filterMultiAsset,
    mapMaybeMultiAsset,
 )
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.State (UTxO (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Tx.Balance (
    BalanceError (..),
    BalanceResult (..),
    CollateralUtxos (..),
    balanceTxWith,
 )
import Control.Applicative ((<|>))
import Control.Monad (forM_, when)
import Data.Bifoldable (bifoldMap)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Either (lefts, rights)
import Data.Foldable (toList)
import Data.List (elemIndex, sortOn)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust)
import Data.Ord (Down (..))
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Word (Word32)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.State.Assemble (inlineDatumOf)

{- | The budget a purpose is declared at until a caller has measured it: the
transactions are evaluated under it to find what each purpose needs.
-}
scriptExUnits :: ExUnits
scriptExUnits = ExUnits 12_000_000 7_000_000_000

hashProofExUnits :: ExUnits
hashProofExUnits = ExUnits 14_000_000 10_000_000_000

-- | The budget of the hash-proof burn, which does no hashing.
hashProofBurnExUnits :: ExUnits
hashProofBurnExUnits = ExUnits 500_000 500_000_000

hashProofBurnRedeemer :: PLC.Data
hashProofBurnRedeemer = hashProofBurnData

-- | The redeemers of a set of purposes, each with its budget or the fallback.
redeemerMap ::
    Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    [(ConwayPlutusPurpose AsIx ConwayEra, PLC.Data, ExUnits)] ->
    Redeemers ConwayEra
redeemerMap budgets purposes =
    Redeemers $
        Map.fromList
            [ (purpose, (Ledger.Data redeemer, Map.findWithDefault fallback purpose budgets))
            | (purpose, redeemer, fallback) <- purposes
            ]

purposeSet ::
    [(ConwayPlutusPurpose AsIx ConwayEra, PLC.Data, ExUnits)] ->
    Set (ConwayPlutusPurpose AsIx ConwayEra)
purposeSet purposes = Set.fromList [purpose | (purpose, _, _) <- purposes]

-- | The ledger value of one token.
tokenValue :: PolicyID -> ByteString -> Integer -> MultiAsset
tokenValue policy name quantity =
    MultiAsset $
        Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) quantity)

{- | The minting-purpose index of one policy in a transaction's mint map.

Ledger minting purposes are indexed by the policy's position in the sorted mint
map.
-}
mintingIndex :: PolicyID -> MultiAsset -> Word32
mintingIndex policy (MultiAsset assets) =
    case elemIndex policy (Map.keys assets) of
        Just index -> fromIntegral index
        Nothing -> error "mintingIndex: policy absent from the mint map"

coinOf :: TxOut ConwayEra -> Integer
coinOf out = unCoin (out ^. coinTxOutL)

assetsOf :: TxOut ConwayEra -> MultiAsset
assetsOf out = let MaryValue _ assets = out ^. valueTxOutL in assets

{- | Whether an output of the payer is its to spend, as funding or as collateral. It carries no reference
script: a wallet that has deployed before holds its reference outputs at its own address, and spending one
destroys it. And it carries no datum, or, at a plain key address (a payment key and no stake part), the
application's repayment datum inline: the refund of a returned request, the premium of an advance, any
payment the application made to that key. Every other datum, inline or by hash, is left alone. The outputs
offered are those read at the payer's own address, so a plain key address here is the payer's own.
-}
isFundable :: TxOut ConwayEra -> Bool
isFundable out =
    out ^. referenceScriptTxOutL == SNothing
        && (out ^. datumTxOutL == Ledger.NoDatum || repaidToAKey)
  where
    repaidToAKey = atPlainKeyAddress && isJust (inlineDatumOf out >>= repaymentNamedBy)
    atPlainKeyAddress = case out ^. addrTxOutL of
        Addr _ (KeyHashObj _) StakeRefNull -> True
        _ -> False

{- | Whether an output may be the seed, the funding or the collateral: Singular's 'adaOnlyOut', which tests native assets and a
reference script, and 'isFundable', whose test of the datum Singular does not make.
-}
isPlainFunding :: FundingRules -> TxOut ConwayEra -> Bool
isPlainFunding rules out = ruleAdaOnly rules out && isFundable out

hasAssets :: TxOut ConwayEra -> Bool
hasAssets = (/= mempty) . assetsOf

{- | The outputs that fund a transaction: the ones that pay its fee and the change, one of
which is its collateral, as in public Singular: a transaction is funded and collateralised from
the same ada-only output of the wallet.
-}
data Funding = Funding
    { fundingInputs :: ![(TxIn, TxOut ConwayEra)]
    , fundingCollateral :: !(TxIn, TxOut ConwayEra)
    }

{- | The outputs of a payer in the order they are spent: those without native
assets first, each group largest first, and outputs of equal amount by output reference, the lower first.
-}
spendOrder :: [(TxIn, TxOut ConwayEra)] -> [(TxIn, TxOut ConwayEra)]
spendOrder = sortOn (\(reference, out) -> (hasAssets out, Down (coinOf out), reference)) . filter (isFundable . snd)

-- | The first outputs of the spending order, as many as the given count and every more.
spendingSets :: Int -> [(TxIn, TxOut ConwayEra)] -> [[(TxIn, TxOut ConwayEra)]]
spendingSets least funds =
    [take count ordered | count <- [least .. length ordered]]
  where
    ordered = spendOrder funds

{- | What a payer's outputs can fund, best first: the outputs of the spending order, one more at a
time and without a limit on their number, the first of them alone when it covers the transaction.
The collateral is the one of them that Singular's 'selectFunding' chooses: the largest output of
lovelace alone among those spent, so that one output of lovelace alone is the whole wallet
needed. The outputs excluded are spent by the transaction already.
-}
fundings :: FundingRules -> [TxIn] -> [(TxIn, TxOut ConwayEra)] -> [Funding]
fundings rules excluded funds =
    [ Funding inputs collateral
    | inputs <- spendingSets 1 (filter ((`notElem` excluded) . fst) funds)
    , Right collateral <- [ruleSelect rules Nothing (filter (isPlainFunding rules . snd) inputs)]
    ]

-- | The first attempt that builds, or the failure of the first attempt.
firstSuccess :: [Either RegistryTransactionError a] -> Either RegistryTransactionError a
firstSuccess attempts = case rights attempts of
    built : _ -> Right built
    [] -> case lefts attempts of
        failure : _ -> Left failure
        [] -> Left (NotEnoughFunds "the payer has no output to spend")

{- | Build on the first funding that builds when the transaction is declared at
the placeholder budgets, and on exactly that funding under the budgets given:
the outputs a transaction spends do not depend on the units a caller measured,
so the purposes it carries are the same whatever the budgets.
-}
firstFunded ::
    Budgets ->
    [Funding] ->
    (Budgets -> Funding -> Either RegistryTransactionError a) ->
    Either RegistryTransactionError a
firstFunded budgets candidates attempt = do
    chosen <- choose Nothing candidates
    attempt budgets chosen
  where
    choose failure [] =
        Left (fromMaybe (NotEnoughFunds "the payer has no output to spend") failure)
    choose failure (candidate : rest) = case attempt Map.empty candidate of
        Right _ -> Right candidate
        Left tooLarge@(TransactionTooLarge _ _) -> Left tooLarge
        Left tooLarge@(ReferenceScriptsTooLarge _ _) -> Left tooLarge
        Left other -> choose (failure <|> Just other) rest

{- | The transaction with its inputs, its fixed outputs, a change output and the
ledger's minimum fee: the change takes the lovelace and the native assets the
inputs hold and the outputs, the donation and the fee do not. The collateral
must cover its share of the fee, and the change must hold its own minimum.
-}
balanced ::
    PParams ConwayEra ->
    -- | the outputs read by reference, whose scripts the fee pays for
    [(TxIn, TxOut ConwayEra)] ->
    -- | what the transaction spends
    [(TxIn, TxOut ConwayEra)] ->
    -- | what it pays besides the change
    [TxOut ConwayEra] ->
    -- | where the change goes
    Addr ->
    Funding ->
    -- | the transaction without inputs, outputs and fee
    ConwayTx ->
    Either RegistryTransactionError ConwayTx
balanced parameters resolved spent fixed changeAddress funding template = do
    result <-
        first balanceRefused $
            balanceTxWith parameters spent (CollateralUtxos []) resolved changeAddress Nothing withOutputs
    let tx = balancedTx result
    case reverse (toList (tx ^. bodyTxL . outputsTxBodyL)) of
        change : _
            | change ^. coinTxOutL < getMinCoinTxOut parameters change -> Left (FeeRefused insufficient)
        _ -> pure ()
    let scripts = fromIntegral (txNonDistinctRefScriptsSize (UTxO (Map.fromList (resolved <> spent))) tx)
        scriptsLimit = fromIntegral (parameters ^. ppMaxRefScriptSizePerTxG)
    when (scripts > scriptsLimit) $
        Left (ReferenceScriptsTooLarge scripts scriptsLimit)
    withinSize parameters =<< withinOutputRules parameters tx
  where
    -- the public builder takes the inputs, adds the change, prices the fee with the reference scripts resolved, takes
    -- the donation out of the change and, at the fee it ends with, declares the total collateral and returns the rest
    -- of the collateral input to the payer
    withOutputs =
        template
            & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList (fixed <> tokenOutputs)
            & bodyTxL . collateralInputsTxBodyL .~ Set.singleton (fst (fundingCollateral funding))
    -- what the transaction leaves of the tokens its inputs hold and it mints: an output of its own, so that the change holds
    -- lovelace alone, as the change of public Singular's builders does and the payer's next transaction needs
    leftover =
        filterMultiAsset
            (\_ _ quantity -> quantity > 0)
            ( foldMap (assetsOf . snd) spent
                <> (template ^. bodyTxL . mintTxBodyL)
                <> mapMaybeMultiAsset (\_ _ quantity -> Just (negate quantity)) (foldMap assetsOf fixed)
            )
    tokenOutputs
        | leftover == mempty = []
        | otherwise = [carrying]
    carrying =
        let probe = mkBasicTxOut changeAddress (MaryValue (Coin 0) leftover)
            atFirst = getMinCoinTxOut parameters probe
            atSecond = getMinCoinTxOut parameters (probe & coinTxOutL .~ atFirst)
         in probe & coinTxOutL .~ max atFirst atSecond
    insufficient = "the outputs that fund the transaction do not hold its payments, its fee and a change output"
    balanceRefused = \case
        InsufficientFee{} -> FeeRefused insufficient
        FeeNotConverged -> FeeRefused "the fee did not settle"
        CollateralShortfall{} -> NotEnoughFunds "the collateral does not cover the fee"

{- | A built transaction, refused when one of its outputs, the return of the collateral among them, breaks one of the ledger's two rules on an
output, which the evaluation of the scripts does not look at: the least lovelace it may hold and the largest value it may have. Both are asked of
the ledger's own functions under the run's parameters, so nothing the node accepts is refused.
-}
withinOutputRules :: PParams ConwayEra -> ConwayTx -> Either RegistryTransactionError ConwayTx
withinOutputRules parameters tx = do
    forM_ (zip [0 ..] outputs) $ \(index, out) -> do
        let holds = out ^. coinTxOutL
            least = getMinCoinTxOut parameters out
        when (holds < least) $
            Left (OutputUnderMinimum index (unCoin holds) (unCoin least))
        forM_ (bifoldMap toList (const []) (validateOutputTooBigUTxO parameters [out])) $ \case
            OutputTooBigUTxO ((size, largest, _) :| _) -> Left (OutputValueTooLarge index (toInteger size) (toInteger largest))
            _ -> pure ()
    pure tx
  where
    outputs = toList (tx ^. bodyTxL . outputsTxBodyL) <> toList (tx ^. bodyTxL . collateralReturnTxBodyL)

-- | A built transaction, refused when its size with the room a signature takes is over the largest a transaction may have.
withinSize :: PParams ConwayEra -> ConwayTx -> Either RegistryTransactionError ConwayTx
withinSize parameters tx = do
    let size = fromIntegral (tx ^. sizeTxF) + signatureAllowance
        limit = fromIntegral (parameters ^. ppMaxTxSizeL)
    when (size > limit) $
        Left (TransactionTooLarge size limit)
    pure tx

{- | The most one signature of the payer adds to a transaction: the key of the witness set's entry (1 byte), the tag of a set (3), the headers of
the list and of the pair (2), the verification key (34) and the signature (66).
-}
signatureAllowance :: Integer
signatureAllowance = 106
