{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.TestSupport.Indexer
Description : Fixtures the indexer, query and CLI specs share

The checkpoint address, policy and output the in-memory indexer is filled
with, and the small builders around them. Each definition here was
written out in several specs, byte for byte; a spec that needs another
shape keeps its own.
-}
module Cardano.KERI.TestSupport.Indexer (
    sampleTxIn,
    blockHash,
    applyBatch,
    inlineDatum,
    plutusData,
    checkpointPolicy,
    checkpointLedgerAddress,
    checkpointAddress,
    checkpointOutput,
    countingRunner,
) where

import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (V2), KeyStateView (..), liveOfKeyState)
import Cardano.KERI.AID.Checkpoint.Message (deriveAidAssetName)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), dataToBinaryData)
import Cardano.Ledger.Api.Tx.Out (datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (Testnet))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (TxOut, eraProtVerLow)
import Cardano.Ledger.Credential (Credential (ScriptHashObj), StakeReference (StakeRefNull))
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Node.Client.UTxOIndexer.Columns (Cols)
import Cardano.Node.Client.UTxOIndexer.Indexer (IndexerHandle (..), UtxoOp (..), applyAtSlot)
import Cardano.Node.Client.UTxOIndexer.Types qualified as Indexer
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Function ((&))
import Data.IORef (IORef, atomicModifyIORef')
import Data.Map.Strict qualified as Map
import Data.Word (Word8)
import Database.KV.Transaction (RunTransaction (..))
import Lens.Micro ((.~))
import PlutusCore.Data qualified as PLC
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (ToData (..))

-- | A transaction input whose id is the byte repeated, at index 0.
sampleTxIn :: Word8 -> Indexer.TxIn
sampleTxIn byte = Indexer.TxIn (BS.replicate 32 byte) 0

-- | A block hash that is the byte repeated.
blockHash :: Word8 -> Indexer.BlockHash
blockHash byte = Indexer.BlockHash (BS.replicate 32 byte)

-- | Apply one block of operations to the indexer at a slot.
applyBatch :: IndexerHandle -> Int -> Word8 -> [UtxoOp] -> IO ()
applyBatch handle slot hashByte =
    applyAtSlot handle (Indexer.SlotNo (fromIntegral slot)) (blockHash hashByte)

-- | An inline datum of plutus data.
inlineDatum :: PLC.Data -> Datum ConwayEra
inlineDatum datum = Datum (dataToBinaryData (Data datum))

-- | The plutus data of a value.
plutusData :: (ToData a) => a -> PLC.Data
plutusData value =
    let BuiltinData datum = toBuiltinData value
     in datum

-- | The checkpoint policy of the fixtures: 28 bytes of 0x41.
checkpointPolicy :: PolicyID
checkpointPolicy =
    PolicyID $
        ScriptHash $
            case hashFromBytes (BS.replicate 28 0x41) of
                Just h -> h
                Nothing -> error "TestSupport.Indexer: invalid checkpoint policy id width"

-- | The script address of the checkpoint policy, as the ledger has it.
checkpointLedgerAddress :: Addr
checkpointLedgerAddress =
    let PolicyID scriptHash = checkpointPolicy
     in Addr Testnet (ScriptHashObj scriptHash) StakeRefNull

-- | The same address, as the indexer has it.
checkpointAddress :: Indexer.Address
checkpointAddress = Indexer.Address (serialiseAddr checkpointLedgerAddress)

-- | A live checkpoint output of the identifier, holding its asset and the datum.
checkpointOutput :: ByteString -> KeyStateView -> Indexer.TxOut
checkpointOutput aid datum =
    Indexer.TxOut $
        serialize'
            (eraProtVerLow @ConwayEra)
            (baseTxOut & datumTxOutL .~ inlineDatum (plutusData (V2 (liveOfKeyState "" 0 datum))))
  where
    baseTxOut :: TxOut ConwayEra
    baseTxOut =
        mkBasicTxOut
            checkpointLedgerAddress
            ( MaryValue
                (Coin 5_000_000)
                ( MultiAsset $
                    Map.singleton
                        checkpointPolicy
                        (Map.singleton (AssetName . SBS.toShort $ deriveAidAssetName aid) 1)
                )
            )

-- | A runner that counts the transactions it runs.
countingRunner ::
    IORef Int ->
    RunTransaction IO cf Cols op ->
    RunTransaction IO cf Cols op
countingRunner counter runner =
    RunTransaction
        { runTransaction = \tx -> do
            atomicModifyIORef' counter (\n -> (n + 1, ()))
            runTransaction runner tx
        }
