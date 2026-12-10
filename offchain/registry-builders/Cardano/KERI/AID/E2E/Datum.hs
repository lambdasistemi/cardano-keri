{- |
Module      : Cardano.KERI.AID.E2E.Datum
Description : Reading a @FromData@ value out of an output for the cage e2e builder

Adapts the read-only @Cardano.MPFS.OnChain.Datum@ precedent: read a @FromData@ value back out of a spent 'TxOut'. Writing a datum and reading its raw
Plutus data are Singular's ('Singular.Registry.TxBuilder.Internal.mkInlineDatum', 'Singular.State.Assemble.inlineDatumOf').
-}
module Cardano.KERI.AID.E2E.Datum (
    extractDatum,
) where

import Cardano.Ledger.Api.Scripts.Data (
    Data (..),
    Datum (..),
    binaryDataToData,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL)
import Cardano.Ledger.Conway (ConwayEra)
import Lens.Micro ((^.))
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (FromData (..))

-- | Read a @FromData@ value out of a spent output's inline datum.
extractDatum :: (FromData a) => TxOut ConwayEra -> Maybe a
extractDatum txOut =
    case txOut ^. datumTxOutL of
        Datum bd ->
            let Data plcData = binaryDataToData bd
             in fromBuiltinData (BuiltinData plcData)
        _ -> Nothing
