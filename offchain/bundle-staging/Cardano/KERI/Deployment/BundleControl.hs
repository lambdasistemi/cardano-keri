{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.BundleControl
Description : Deliberate violations of an unsigned bundle, each of which one check of @singular bundle-check@ must refuse.

@singular bundle-check@ reads a bundle against the chain and reports ten checks for each of its transactions. The journeys that stage a bundle for an
external signer also show that the check can fail: a copy of the bundle with one thing wrong is checked, and the check the violation concerns must be among
the failed ones, at the transaction that was violated and at no earlier one. A control here is that one violation, applied to the bundle file and nothing
else: it reads no chain, opens no key and sends nothing. The violations that need the chain read to be wrong (a lowered size limit, an output the provider
does not prove unspent or reports spent) are Singular's own reads, and are proved in Singular's own suite.
-}
module Cardano.KERI.Deployment.BundleControl (
    Control (..),
    controls,
    applicablePosition,
    applyControl,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.Scripts (ExUnits (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api (
    bodyTxL,
    collateralInputsTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    rdmrsTxWitsL,
    scriptIntegrityHashTxBodyL,
    treasuryDonationTxBodyL,
    vldtTxBodyL,
    witsTxL,
 )
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), mkTxIxPartial)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Slot (SlotNo (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Tx.Ledger (ConwayTx)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..))
import Cardano.Wallet.Tools.Ledger.Envelope (decodeTransactionEnvelope, transactionEnvelope)
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, isJust, listToMaybe)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word64)
import Lens.Micro ((%~), (&), (.~), (^.))
import Singular.Registry.Wallet (bech32Address)

-- | One violation: its name, the check that must refuse it, where it applies and what it changes.
data Control = Control
    { controlName :: Text
    , controlFails :: Text
    -- ^ the check of @singular bundle-check@ that must be among the failed ones
    , controlApplies :: BundleTransaction -> ConwayTx -> Bool
    -- ^ whether the transaction can be violated this way: a budget needs a redeemer, collateral needs a script
    , controlTx :: ConwayTx -> ConwayTx
    -- ^ the change to the transaction
    , controlDeadline :: Maybe Word64 -> Maybe Word64
    -- ^ the change to the deadline the bundle records for it
    , controlBundle :: Bundle -> Bundle
    -- ^ the change to the rest of the bundle
    }

-- | The violations a bundle file can carry, each beside the check of @singular bundle-check@ that must refuse it.
controls :: [Control]
controls =
    [ onTransaction "fee-zero" "minimum-fee" (\_ tx -> tx ^. bodyTxL . feeTxBodyL /= Coin 0) (\tx -> tx & bodyTxL . feeTxBodyL .~ Coin 0)
    , onTransaction "integrity-dropped" "script-integrity" (\_ tx -> tx ^. bodyTxL . scriptIntegrityHashTxBodyL /= SNothing) (\tx -> tx & bodyTxL . scriptIntegrityHashTxBodyL .~ SNothing)
    , onTransaction "placeholder-budget" "execution-budget" hasRedeemers (budgeted (ExUnits 0 0))
    , onTransaction "budget-over-limit" "execution-budget" hasRedeemers (budgeted (ExUnits 1_000_000_000_000_000 1_000_000_000_000_000))
    , onTransaction "collateral-dropped" "collateral" (\_ tx -> not (null (tx ^. bodyTxL . collateralInputsTxBodyL))) (\tx -> tx & bodyTxL . collateralInputsTxBodyL .~ Set.empty)
    , onTransaction "fee-plus-one" "balance" (\_ _ -> True) (\tx -> tx & bodyTxL . feeTxBodyL %~ \(Coin c) -> Coin (c + 1))
    , onTransaction "donation-added" "balance" (\_ _ -> True) (\tx -> tx & bodyTxL . treasuryDonationTxBodyL %~ \(Coin c) -> Coin (c + 1))
    , onTransaction "input-invented" "inputs-resolved" (\_ tx -> not (null (tx ^. bodyTxL . inputsTxBodyL))) $ \tx ->
        tx
            & bodyTxL . inputsTxBodyL %~ \ins -> case Set.toList ins of
                TxIn producer _ : _ -> Set.insert (TxIn producer (mkTxIxPartial 65000)) ins
                [] -> ins
    , -- the bound and the recorded deadline agree and the bound is slot zero: only its being after the tip is violated
      (onTransaction "validity-expired" "validity" hasUpperBound (\tx -> tx & bodyTxL . vldtTxBodyL %~ \(ValidityInterval lower _) -> ValidityInterval lower (SJust (SlotNo 0))))
        { controlDeadline = const (Just 0)
        }
    , -- the body is untouched and the bundle records another deadline: only the agreement is violated
      (onTransaction "deadline-disagrees" "validity" (\entry _ -> isJust (bundleTxDeadline entry)) id)
        { controlDeadline = fmap (+ 1)
        }
    , onTransaction "no-upper-bound" "validity" hasUpperBound (\tx -> tx & bodyTxL . vldtTxBodyL %~ \(ValidityInterval lower _) -> ValidityInterval lower SNothing)
    , -- every address that must sign is replaced by one that pays nothing in the bundle
      (onTransaction "payer-unknown" "payer" (\_ _ -> True) id)
        { controlBundle = \bundle -> bundle{bundleSigners = stranger :| []}
        }
    ]
  where
    onTransaction name check applies change = Control name check applies change id id
    hasRedeemers _ tx = let Redeemers m = tx ^. witsTxL . rdmrsTxWitsL in not (Map.null m)
    hasUpperBound _ tx = case tx ^. bodyTxL . vldtTxBodyL of
        ValidityInterval _ (SJust _) -> True
        _ -> False
    budgeted units tx = tx & witsTxL . rdmrsTxWitsL %~ \(Redeemers m) -> Redeemers (Map.map (\(datum, _) -> (datum, units)) m)
    stranger = Text.pack (bech32Address (Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x5a))))) StakeRefNull))

{- | The first transaction of the bundle the control can violate, counted from 1, or the reason none can. A transaction that does not decode is not
one; the control is judged at the position it names.
-}
applicablePosition :: Control -> Bundle -> Either String Int
applicablePosition control bundle =
    maybe
        (Left ("no transaction of the bundle can be violated by " <> Text.unpack (controlName control)))
        Right
        (listToMaybe [position | (position, entry) <- zip [1 ..] (toList (bundleTransactions bundle)), Right tx <- [decodeTransactionEnvelope (bundleTxEnvelope entry)], controlApplies control entry tx])

{- | The bundle with the control applied to the transaction at the position (counted from 1): its body changed and re-encoded, the deadline it records changed
as the control says, and the identity it records left as the bundle wrote it. Nothing else of the bundle moves.
-}
applyControl :: Control -> Int -> Bundle -> Either String Bundle
applyControl control position bundle = do
    entries <- Right (toList (bundleTransactions bundle))
    entry <- maybe (Left ("the bundle has no transaction " <> show position)) Right (listToMaybe (drop (position - 1) entries))
    tx <- decodeTransactionEnvelope (bundleTxEnvelope entry)
    let violated = entry{bundleTxEnvelope = transactionEnvelope (controlTx control tx), bundleTxDeadline = controlDeadline control (bundleTxDeadline entry)}
        replaced = [if index == position then violated else other | (index, other) <- zip [1 ..] entries]
    pure (controlBundle control bundle{bundleTransactions = NE.fromList replaced})
