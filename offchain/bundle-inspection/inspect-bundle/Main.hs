{- |
Module      : Main
Description : Inspect the unsigned bundle of a registry command against the chain it is for, before it is signed.

@ckeri-inspect-bundle --bundle FILE --koios-url URL [--report FILE]@ reads the bundle, reads the chain through Singular's Koios client
(the tip, the live protocol parameters, the outputs the bodies name and whether they are spent), checks every transaction of the bundle
('Cardano.KERI.Deployment.BundleInspection') and prints one JSON report: the reads it made, the numbers of every check, the verdicts. It
exits 0 when every check of every transaction passes and 1 otherwise; it opens no key and sends nothing.
-}
module Main (main) where

import Cardano.KERI.Deployment.BundleInspection (
    Control (..),
    Finding (..),
    Reads (..),
    TransactionReport (..),
    Verdict (..),
    controls,
    inspectBundle,
    inspectDecoded,
    reportPasses,
 )
import Cardano.Ledger.Api (bodyTxL, collateralInputsTxBodyL, inputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx (txIdTx)
import Cardano.Ledger.Slot (SlotNo)
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Tx.Ledger (ConwayTx)
import Control.Monad (when)
import Data.Aeson (Value, object, (.=))
import Data.Aeson qualified as Aeson
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as LBS
import Data.Foldable (find, toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List.NonEmpty (nonEmpty)
import Data.Map.Strict qualified as Map
import Data.Maybe (listToMaybe)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Lens.Micro ((^.))
import Singular.CLI.FlagGroup (signerAddress)
import Singular.Provider.Koios.Client (Koios (..), defaultClientConfig)
import Singular.Provider.Koios.Client qualified as Client
import Singular.Provider.Koios.Http (defaultHttpConfig, newHttpTransport)
import Singular.Provider.Koios.Wire qualified as Wire
import Singular.Registry.Bundle (Bundle (..), BundleTransaction (..), decodeBundle, decodeTransactionEnvelope)
import System.Environment (getArgs)
import System.Exit (ExitCode (..), exitSuccess, exitWith)
import System.IO (hPutStrLn, stderr)

main :: IO ()
main = do
    arguments <- getArgs
    when (arguments == ["--list-controls"]) $ mapM_ (putStrLn . Text.unpack . controlName) controls >> exitSuccess
    (bundlePath, url, reportPath, chosen) <- either die' pure (parseArguments arguments)
    bundle <- BS.readFile bundlePath >>= either (die' . show) pure . decodeBundle
    transactions <-
        either die' pure $
            traverse (decodeTransactionEnvelope . bundleTxEnvelope) (bundleTransactions bundle)
    payers <- either die' pure (traverse signerAddress (toList (bundleSigners bundle)))
    transport <- newHttpTransport (defaultHttpConfig (Text.pack url)) >>= either (die' . show) pure
    let client = Koios defaultClientConfig transport
    journal <- newIORef []
    let record line = modifyIORef' journal (<> [line])
        answered :: (Show e) => Text -> Either e a -> IO a
        answered call = either (\e -> die' (Text.unpack call <> " failed: " <> show e)) pure
    -- what the bundle's own transactions create is not on the chain yet: only the rest is read
    let bundleIds = Set.fromList (map txIdTx (toList transactions))
        named = foldMap namedBy transactions
        onChain = Set.filter (\(TxIn producer _) -> producer `Set.notMember` bundleIds) named
        producers = Set.toList (Set.map (\(TxIn producer _) -> producer) onChain)
    tip <- Client.tip client >>= answered "tip"
    record ("tip: slot " <> Text.pack (show (Wire.tipSlot tip)))
    params <- Client.cliProtocolParams client >>= answered "cli_protocol_params"
    record "cli_protocol_params: the live parameters"
    infos <- case nonEmpty producers of
        Nothing -> pure []
        Just ids -> do
            record ("tx_info: " <> Text.pack (show (length producers)) <> " transaction(s) named by the bodies' inputs, reference inputs and collateral")
            Client.txInfo client (toList ids) >>= answered "tx_info"
    let created = Map.fromList [(i, o) | info <- infos, (i, o) <- Wire.txInfoOutputs info]
        outputs = Map.restrictKeys created onChain
    (spent, unspent) <- case nonEmpty (Set.toList onChain) of
        Nothing -> pure (Set.empty, Set.empty)
        Just refs -> do
            record ("utxo_info: " <> Text.pack (show (Set.size onChain)) <> " output reference(s)")
            rows <- Client.utxoInfo client refs >>= answered "utxo_info"
            pure
                ( Set.fromList [Wire.utxoInfoReference row | row <- rows, Wire.utxoInfoSpent row]
                , Set.fromList [Wire.utxoInfoReference row | row <- rows, not (Wire.utxoInfoSpent row)]
                )
    let reads' =
            Reads
                { readParams = params
                , readTipSlot = Wire.tipSlot tip
                , readOutputs = outputs
                , readSpent = spent
                , readUnspent = unspent
                , readPayer = payers
                }
        reports = inspectBundle reads' (bundleTransactions bundle)
    reads'' <- readIORef journal
    case chosen of
        Nothing -> finish bundle (Wire.tipSlot tip) reads'' reports reportPath
        Just name -> do
            control <- maybe (die' ("no control named " <> name)) pure (find ((== Text.pack name) . controlName) controls)
            -- one transaction at a time is violated (the reads, when the control is about them, for all): what an earlier transaction of the bundle
            -- spends is untouched, and what a later one spends of it is the cost of the violation, so the control is judged at the violated transaction
            let changed = controlReads control reads'
                entries = [(bundleTxDeadline entry, decodeTransactionEnvelope (bundleTxEnvelope entry)) | entry <- toList (bundleTransactions bundle)]
                violatedAt k = inspectDecoded changed [if i == k then (controlDeadline control changed d, fmap (controlTx control changed) t) else (d, t) | (i, (d, t)) <- zip [1 :: Int ..] entries]
                failedAt report = [findingName f | f <- reportFindings report, findingVerdict f == Failed]
                reasonGiven report = or [controlReason control `Text.isInfixOf` findingDetail f | f <- reportFindings report, findingName f == controlFails control, findingVerdict f == Failed]
                judged = [(k, failedAt (reports' !! (k - 1)), all (null . failedAt) (take (k - 1) reports') && reasonGiven (reports' !! (k - 1))) | k <- [1 .. length entries], let reports' = violatedAt k]
                refusals = [k | (k, failed, clean) <- judged, controlFails control `elem` failed, clean]
                held = not (null refusals)
                together = [failed | (k, failed, _) <- judged, Just k == listToMaybe refusals]
            LBS.putStr (Aeson.encode (object ["control" .= controlName control, "must-fail" .= controlFails control, "refused-at-positions" .= refusals, "failed-at-first-refusal" .= concat together, "refused" .= held]))
            putStrLn ""
            exitWith (if held then ExitSuccess else ExitFailure 1)

finish :: Bundle -> SlotNo -> [Text] -> [TransactionReport] -> Maybe FilePath -> IO ()
finish bundle tip journal reports reportPath = do
    let document = reportValue bundle tip journal reports
    maybe (pure ()) (\path -> LBS.writeFile path (Aeson.encode document)) reportPath
    LBS.putStr (Aeson.encode document)
    putStrLn ""
    exitWith (if reportPasses reports then ExitSuccess else ExitFailure 1)

-- | Every output the body names: its inputs, its reference inputs and its collateral.
namedBy :: ConwayTx -> Set TxIn
namedBy tx = Set.unions [body inputsTxBodyL, body referenceInputsTxBodyL, body collateralInputsTxBodyL]
  where
    body l = tx ^. bodyTxL . l

reportValue :: Bundle -> SlotNo -> [Text] -> [TransactionReport] -> Value
reportValue bundle tip journal reports =
    object
        [ "command" .= bundleCommand bundle
        , "network-magic" .= bundleNetworkMagic bundle
        , "tip-slot" .= show tip
        , "provider-reads" .= journal
        , "passed" .= reportPasses reports
        , "transactions"
            .= [ object
                    [ "position" .= reportPosition r
                    , "identity" .= reportIdentity r
                    , "checks"
                        .= [ object ["check" .= findingName f, "verdict" .= (if findingVerdict f == Passed then "passed" else "failed" :: Text), "detail" .= findingDetail f]
                           | f <- reportFindings r
                           ]
                    ]
               | r <- reports
               ]
        ]

parseArguments :: [String] -> Either String (FilePath, String, Maybe FilePath, Maybe String)
parseArguments = go Nothing Nothing Nothing Nothing
  where
    go (Just b) (Just u) r c [] = Right (b, u, r, c)
    go _ _ _ _ [] = Left "usage: ckeri-inspect-bundle --bundle FILE --koios-url URL [--report FILE | --control NAME] | --list-controls"
    go _ u r c ("--bundle" : b : rest) = go (Just b) u r c rest
    go b _ r c ("--koios-url" : u : rest) = go b (Just u) r c rest
    go b u _ c ("--report" : r : rest) = go b u (Just r) c rest
    go b u r _ ("--control" : c : rest) = go b u r (Just c) rest
    go _ _ _ _ (other : _) = Left ("unknown argument " <> other)

die' :: String -> IO a
die' message = hPutStrLn stderr message >> exitWith (ExitFailure 2)
