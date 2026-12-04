{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.BundleInspection
Description : What a wallet owner checks in an unsigned bundle before signing it.

The transactions of a Singular bundle are unsigned. Before they are signed, each one is read against the chain it will leave for: the
live protocol parameters, the tip, and the outputs its inputs, reference inputs and collateral name. A transaction of the bundle may spend
what an earlier one of the same bundle creates, so those outputs are laid over what the chain holds, in the bundle's order.

Every check names one thing the owner would otherwise take on trust:

* @inputs-resolved@: every input, reference input and collateral input is an output the chain holds or an earlier transaction of the bundle creates;
* @inputs-unspent@: none of the chain's outputs it names is already spent;
* @minimum-fee@: the fee is at least the minimum recomputed from the size the signed transaction will have (dummy witnesses of the expected key
  count), the execution prices and the bytes of the reference scripts it reads;
* @script-integrity@: the integrity hash the body states is the one recomputed from the live cost models of the languages it uses, its redeemers and its datums;
* @signed-size@: the signed size is within the transaction size limit;
* @execution-budget@: the redeemers' budgets are evaluated (none is the placeholder) and their total is within the transaction limits;
* @collateral@: a transaction with scripts names collateral within the limit at key addresses of the payer, whose net lovelace covers the
  percentage of the fee, carries no assets, and agrees with the total collateral the body states;
* @balance@: inputs and minted value equal outputs and fee, exactly;
* @payer@: the fee is paid from the payer's outputs and the collateral return goes back to the payer;
* @validity@: the validity upper bound is finite, is the deadline the bundle records, and is after the tip.

A check that cannot be computed because an input is not resolved fails; it is never skipped.
-}
module Cardano.KERI.Deployment.BundleInspection (
    Reads (..),
    Verdict (..),
    Finding (..),
    TransactionReport (..),
    Control (..),
    controls,
    inspectBundle,
    inspectDecoded,
    inspectTransaction,
    preSigningCountRefusals,
    postSubmitCountRefusals,
    windowRefusals,
    receiptStatedBodies,
    ledgerHorizonSlot,
    stagesLongBound,
    reportPasses,
    findingNames,
) where

import Cardano.Crypto.DSIGN.Class (rawDeserialiseSigDSIGN, rawDeserialiseVerKeyDSIGN)
import Cardano.Crypto.Hash.Class (hashToTextAsHex)
import Cardano.Ledger.Address (Addr (..), Withdrawals (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppCollateralPercentageL, ppMaxCollateralInputsL, ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (ExUnits (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api (
    PParams,
    addrTxWitsL,
    bodyTxL,
    certsTxBodyL,
    collateralInputsTxBodyL,
    collateralReturnTxBodyL,
    datsTxWitsL,
    feeTxBodyL,
    inputsTxBodyL,
    mintTxBodyL,
    outputsTxBodyL,
    ppMaxTxSizeL,
    rdmrsTxWitsL,
    referenceInputsTxBodyL,
    scriptIntegrityHashTxBodyL,
    totalCollateralTxBodyL,
    treasuryDonationTxBodyL,
    valueTxOutL,
    vldtTxBodyL,
    withdrawalsTxBodyL,
    witsTxL,
 )
import Cardano.Ledger.Api.Tx (estimateMinFeeTx, sizeTxF, txIdTx)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..), mkTxIxPartial)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Core (proposalProceduresTxBodyL)
import Cardano.Ledger.Conway.PParams ()
import Cardano.Ledger.Credential (Credential (..))
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.Keys (VKey (..))
import Cardano.Ledger.Keys.WitVKey (WitVKey (..))
import Cardano.Ledger.Mary.Value (MaryValue (..), MultiAsset, filterMultiAsset, mapMaybeMultiAsset)
import Cardano.Ledger.Slot (SlotNo (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Tx.Ledger (ConwayTx)
import Cardano.Tx.Scripts (computeScriptIntegrity, languagesUsedInTx, refScriptsSize)
import Cardano.Tx.Witnesses (estimatedKeyWitnessCount)
import Data.Aeson (Result (..), Value (..), fromJSON)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.Foldable (toList)
import Data.List (sort)
import Data.List.NonEmpty (NonEmpty (..))
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word64, Word8)
import Lens.Micro ((%~), (&), (.~), (^.))
import Singular.Registry.Bundle (BundleTransaction (..), decodeTransactionEnvelope)

import Cardano.Crypto.DSIGN (SignedDSIGN (..))

-- | What the chain tells, read before the inspection: the live parameters, the tip, the outputs the bundle names that the chain holds, and which of them are spent.
data Reads = Reads
    { readParams :: PParams ConwayEra
    , readTipSlot :: SlotNo
    , readOutputs :: Map TxIn (TxOut ConwayEra)
    , readSpent :: Set TxIn
    , readUnspent :: Set TxIn
    -- ^ the chain outputs the provider's own row states unspent: the only ones the inspection takes for unspent
    , readPayer :: [Addr]
    -- ^ the addresses that must sign, as the bundle names them
    }

data Verdict = Passed | Failed
    deriving stock (Eq, Show)

-- | One check of one transaction: its name, its verdict and the numbers behind it.
data Finding = Finding
    { findingName :: Text
    , findingVerdict :: Verdict
    , findingDetail :: Text
    }
    deriving stock (Eq, Show)

data TransactionReport = TransactionReport
    { reportPosition :: Int
    -- ^ the place in the bundle, from 1
    , reportIdentity :: Text
    , reportFindings :: [Finding]
    }
    deriving stock (Eq, Show)

-- | The names of the checks, in the order they are reported for each transaction.
findingNames :: [Text]
findingNames =
    [ "inputs-resolved"
    , "inputs-unspent"
    , "minimum-fee"
    , "script-integrity"
    , "signed-size"
    , "execution-budget"
    , "collateral"
    , "balance"
    , "payer"
    , "validity"
    ]

reportPasses :: [TransactionReport] -> Bool
reportPasses reports =
    not (null reports)
        && all (\r -> map findingName (reportFindings r) == findingNames && all ((== Passed) . findingVerdict) (reportFindings r)) reports

{- | Every transaction of the bundle, in its order, against the chain reads, with the outputs of the earlier transactions of the bundle laid over
them. A transaction whose envelope does not decode is one failed finding for each check.
-}
inspectBundle :: Reads -> NonEmpty BundleTransaction -> [TransactionReport]
inspectBundle chain transactions =
    inspectDecoded chain [(bundleTxDeadline entry, decodeTransactionEnvelope (bundleTxEnvelope entry)) | entry <- toList transactions]

-- | The same, for transactions already decoded (or not decodable), each with the deadline its bundle records.
inspectDecoded :: Reads -> [(Maybe Word64, Either String ConwayTx)] -> [TransactionReport]
inspectDecoded chain decoded = go Map.empty Map.empty (zip [1 ..] decoded)
  where
    go _ _ [] = []
    go created consumed ((position, (deadlineOf, parsed)) : rest) = case parsed of
        Left refusal ->
            TransactionReport position "undecodable" [Finding name Failed (Text.pack refusal) | name <- findingNames] : go created consumed rest
        Right tx ->
            let known = Map.union created (readOutputs chain)
                report = TransactionReport position (txIdHex tx) (inspectTransaction chain known consumed deadlineOf tx)
                -- what this body spends is gone for the later ones; a reference input and a collateral input are not spent by a valid transaction
                made = Map.fromList [(TxIn (txIdTx tx) (mkTxIxPartial (toInteger ix)), out) | (ix, out) <- zip [0 :: Int ..] (toList (tx ^. bodyTxL . outputsTxBodyL))]
                spentNow = Map.fromSet (const position) (tx ^. bodyTxL . inputsTxBodyL)
             in report : go (Map.union made created) (Map.union spentNow consumed) rest

-- | The checks for one transaction, given the outputs it can resolve and the deadline its bundle records for it.
inspectTransaction :: Reads -> Map TxIn (TxOut ConwayEra) -> Map TxIn Int -> Maybe Word64 -> ConwayTx -> [Finding]
inspectTransaction chain known consumed deadline tx =
    [ resolved
    , unspent
    , whenResolved minimumFee
    , whenResolved scriptIntegrity
    , whenResolved signedSize
    , executionBudget
    , whenResolved collateral
    , whenResolved balance
    , whenResolved payer
    , validity
    ]
  where
    pp = readParams chain
    body = tx ^. bodyTxL
    spent = body ^. inputsTxBodyL
    refs = body ^. referenceInputsTxBodyL
    colls = body ^. collateralInputsTxBodyL
    needed = Set.unions [spent, refs, colls]
    missing = Set.filter (`Map.notMember` known) needed
    utxoList = [(i, o) | i <- Set.toList needed, Just o <- [Map.lookup i known]]
    spentList = [(i, o) | (i, o) <- utxoList, Set.member i spent]
    fee = body ^. feeTxBodyL
    Redeemers redeemerMap = tx ^. witsTxL . rdmrsTxWitsL
    hasScripts = not (Map.null redeemerMap)

    whenResolved check
        | Set.null missing = check
        | otherwise = Finding (findingNameOf check) Failed ("not computed: " <> Text.pack (show (Set.size missing)) <> " named output(s) unresolved")
    findingNameOf = findingName

    resolved
        | Set.null missing = Finding "inputs-resolved" Passed (Text.pack (show (Set.size needed)) <> " outputs named, all resolved")
        | otherwise = Finding "inputs-resolved" Failed ("unresolved: " <> Text.intercalate ", " (map renderIn (Set.toList missing)))
    unspent =
        let held = Set.filter (`Map.member` readOutputs chain) needed
            reportedSpent = Set.filter (`Set.member` readSpent chain) held
            unproved = Set.filter (\i -> i `Set.notMember` readSpent chain && i `Set.notMember` readUnspent chain) held
            earlier = [(i, k) | i <- Set.toList needed, Just k <- [Map.lookup i consumed]]
         in reasoned
                "inputs-unspent"
                [ (Set.null reportedSpent, "the provider reports it spent: " <> refsText reportedSpent)
                , (Set.null unproved, "no proof that a chain output is unspent (the provider's answer has no row saying so): " <> refsText unproved)
                , (null earlier, "already spent by transaction " <> Text.intercalate ", already spent by transaction " [int k <> ": " <> renderIn i | (i, k) <- earlier])
                ]
                (int (Set.size held) <> " chain output(s) and " <> int (Set.size needed - Set.size held) <> " of earlier bodies named; " <> int (Set.size (Set.intersection held (readUnspent chain))) <> " proved unspent by the provider")

    keyWitnessCount = estimatedKeyWitnessCount body (Set.union spent colls) utxoList
    referenceBytes = refScriptsSize (Set.union spent refs) utxoList
    signed = tx & witsTxL . addrTxWitsL .~ Set.fromList (map dummyWitness [1 .. keyWitnessCount])

    minimumFee =
        let minimum' = estimateMinFeeTx pp tx keyWitnessCount 0 referenceBytes
         in reasoned
                "minimum-fee"
                [(fee >= minimum', "fee below the minimum")]
                ("fee " <> coin fee <> ", minimum " <> coin minimum' <> " (" <> int keyWitnessCount <> " key witnesses, " <> int referenceBytes <> " reference script bytes)")

    scriptIntegrity =
        let languages = languagesUsedInTx tx utxoList
            expected = computeScriptIntegrity languages pp (tx ^. witsTxL . rdmrsTxWitsL) (tx ^. witsTxL . datsTxWitsL)
            stated = body ^. scriptIntegrityHashTxBodyL
         in reasoned
                "script-integrity"
                [(stated == expected, "the stated hash is not the recomputed one")]
                ("stated " <> renderHash stated <> ", recomputed " <> renderHash expected <> " from " <> int (Set.size languages) <> " language view(s)")

    signedSize =
        let size = toInteger (signed ^. sizeTxF)
            limit = toInteger (pp ^. ppMaxTxSizeL)
         in reasoned "signed-size" [(size <= limit, "signed size over the limit")] ("signed size " <> Text.pack (show size) <> " bytes, limit " <> Text.pack (show limit))

    executionBudget =
        let units = [u | (_, u) <- Map.elems redeemerMap]
            ExUnits memory steps = foldr (\(ExUnits m s) (ExUnits m' s') -> ExUnits (m + m') (s + s')) (ExUnits 0 0) units
            ExUnits limitMemory limitSteps = pp ^. ppMaxTxExUnitsL
            placeholders = length [() | ExUnits 0 0 <- units]
         in reasoned
                "execution-budget"
                [ (placeholders == 0, "a redeemer carries the placeholder budget")
                , (memory <= limitMemory && steps <= limitSteps, "total budget over the transaction limit")
                ]
                ( int (length units)
                    <> " redeemer(s), "
                    <> int placeholders
                    <> " with the placeholder budget; total memory "
                    <> Text.pack (show memory)
                    <> " of "
                    <> Text.pack (show limitMemory)
                    <> ", steps "
                    <> Text.pack (show steps)
                    <> " of "
                    <> Text.pack (show limitSteps)
                )

    collateral
        | not hasScripts = Finding "collateral" Passed "no redeemer: no collateral is required"
        | otherwise =
            let inputs = [o | (i, o) <- utxoList, Set.member i colls]
                returned = case body ^. collateralReturnTxBodyL of
                    SJust o -> Just o
                    SNothing -> Nothing
                inputValue = foldMap (^. valueTxOutL) inputs
                MaryValue (Coin inputCoin) _ = inputValue
                MaryValue (Coin returnedCoin) returnedAssets = maybe mempty (^. valueTxOutL) returned
                MaryValue _ inputAssets = inputValue
                netAssets = netMulti inputAssets returnedAssets
                netCoin = inputCoin - returnedCoin
                Coin feeCoin = fee
                percent = toInteger (pp ^. ppCollateralPercentageL)
                required = (feeCoin * percent + 99) `div` 100
                limit = fromIntegral (pp ^. ppMaxCollateralInputsL) :: Int
                atKeys = all (isKeyPayment . (^. addrTxOutL)) inputs
                stated = case body ^. totalCollateralTxBodyL of
                    SJust (Coin c) -> Just c
                    SNothing -> Nothing
                statedOk = maybe True (== netCoin) stated
             in reasoned
                    "collateral"
                    [ (not (Set.null colls), "no collateral input")
                    , (Set.size colls <= limit, "more collateral inputs than allowed")
                    , (atKeys, "a collateral input is not at a key address")
                    , (netAssets == mempty, "collateral carries assets")
                    , (netCoin >= required, "collateral below the required percentage of the fee")
                    , (statedOk, "the total collateral stated is not the collateral net of its return")
                    ]
                    ( int (Set.size colls)
                        <> " collateral input(s) of "
                        <> int limit
                        <> " allowed, at key addresses "
                        <> Text.pack (show atKeys)
                        <> "; net "
                        <> Text.pack (show netCoin)
                        <> " lovelace against "
                        <> Text.pack (show required)
                        <> " required ("
                        <> Text.pack (show percent)
                        <> "% of the fee), net assets "
                        <> (if netAssets == mempty then "none" else "present")
                        <> ", total collateral stated "
                        <> maybe "none" (Text.pack . show) stated
                    )

    balance =
        let inputValue = foldMap ((^. valueTxOutL) . snd) spentList
            outputValue = foldMap (^. valueTxOutL) (body ^. outputsTxBodyL)
            MaryValue (Coin inCoin) inAssets = inputValue
            MaryValue (Coin outCoin) outAssets = outputValue
            Coin feeCoin = fee
            minted = body ^. mintTxBodyL
            producedAssets = outAssets <> negateMulti minted
            Coin donation = body ^. treasuryDonationTxBodyL
            withdrawn = sum [c | Coin c <- Map.elems (unWithdrawals (body ^. withdrawalsTxBodyL))]
            movesDeposits = not (null (body ^. certsTxBodyL)) || not (null (body ^. proposalProceduresTxBodyL))
            coinOk = inCoin + withdrawn == outCoin + feeCoin + donation
            assetsOk = netMulti inAssets producedAssets == mempty
         in reasoned
                "balance"
                [ (coinOk, "inputs differ from outputs, fee and treasury donation in lovelace")
                , (assetsOk, "assets do not balance with the mint")
                , (not movesDeposits, "the body carries certificates or governance proposals, whose deposits this check does not balance")
                ]
                ( "inputs "
                    <> Text.pack (show inCoin)
                    <> " lovelace; outputs "
                    <> Text.pack (show outCoin)
                    <> " and fee "
                    <> Text.pack (show feeCoin)
                    <> "; assets balance with the mint: "
                    <> Text.pack (show assetsOk)
                )

    payer =
        let payers = readPayer chain
            collateralInputs = [o | (i, o) <- utxoList, Set.member i colls]
            collateralAtPayer = all (\o -> (o ^. addrTxOutL) `elem` payers) collateralInputs
            returnAtPayer = case body ^. collateralReturnTxBodyL of
                SJust o -> (o ^. addrTxOutL) `elem` payers
                SNothing -> True
            paidFromPayer = any (\(_, o) -> (o ^. addrTxOutL) `elem` payers) spentList
         in reasoned
                "payer"
                [ (paidFromPayer, "no spent input is the payer's")
                , (collateralAtPayer, "a collateral input is not the payer's")
                , (returnAtPayer, "the collateral return is not the payer's")
                ]
                ( "a spent input is the payer's: "
                    <> Text.pack (show paidFromPayer)
                    <> "; collateral inputs at the payer: "
                    <> Text.pack (show collateralAtPayer)
                    <> "; collateral return at the payer: "
                    <> Text.pack (show returnAtPayer)
                )

    validity =
        let ValidityInterval lower upper = body ^. vldtTxBodyL
            SlotNo tip = readTipSlot chain
         in case upper of
                SNothing -> Finding "validity" Failed "refused: no upper bound"
                SJust (SlotNo end) ->
                    reasoned
                        "validity"
                        [ (deadline == Just end, "upper bound is not the bundle's deadline")
                        , (end > tip, "upper bound is not after the tip")
                        , (maybe True (\(SlotNo l) -> l <= end) (strictToMaybe lower), "lower bound is after the upper bound")
                        ]
                        ("upper bound slot " <> Text.pack (show end) <> ", bundle's deadline " <> maybe "none" (Text.pack . show) deadline <> ", tip slot " <> Text.pack (show tip))

    refsText = Text.intercalate ", " . map renderIn . Set.toList
    -- a check with its reasons: it fails when any reason does not hold, and says each one that fails before the numbers
    reasoned name reasons numbers =
        let broken = [why | (ok, why) <- reasons, not ok]
         in if null broken then Finding name Passed numbers else Finding name Failed ("refused: " <> Text.intercalate "; " broken <> " | " <> numbers)
    strictToMaybe (SJust x) = Just x
    strictToMaybe SNothing = Nothing

-- | The body's identity as the bundle and Singular's receipts spell it: 64 hexadecimal digits.
txIdHex :: ConwayTx -> Text
txIdHex tx = let TxId h = txIdTx tx in hashToTextAsHex (extractHash h)

renderIn :: TxIn -> Text
renderIn (TxIn txId ix) = Text.pack (show txId) <> "#" <> Text.pack (show ix)

coin :: Coin -> Text
coin (Coin c) = Text.pack (show c) <> " lovelace"

int :: Int -> Text
int = Text.pack . show

renderHash :: (Show a) => StrictMaybe a -> Text
renderHash (SJust h) = Text.pack (show h)
renderHash SNothing = "none"

isKeyPayment :: Addr -> Bool
isKeyPayment (Addr _ (KeyHashObj _) _) = True
isKeyPayment _ = False

-- | A key witness of no signature at all, distinct by its index: what the signed transaction will carry, for its size.
dummyWitness :: Int -> WitVKey kr
dummyWitness n =
    let vk = fromMaybe (error "dummy verification key") (rawDeserialiseVerKeyDSIGN (BS.pack (replicate 31 0 <> [fromIntegral n :: Word8])))
        sig = fromMaybe (error "dummy signature") (rawDeserialiseSigDSIGN (BS.replicate 64 0))
     in WitVKey (VKey vk) (SignedDSIGN sig)

-- | What is left of the first assets after the second are taken from them, the zero entries dropped.
netMulti :: MultiAsset -> MultiAsset -> MultiAsset
netMulti a b = filterMultiAsset (\_ _ q -> q /= 0) (a <> negateMulti b)

negateMulti :: MultiAsset -> MultiAsset
negateMulti = mapMaybeMultiAsset (\_ _ q -> Just (negate q))

{- | A deliberate violation of one thing the inspection claims to check, applied in memory to the decoded transactions or to the reads, and the
check that must refuse it. A refusal control passes only when the inspection fails exactly there: a check that cannot fail is not a check.
-}
data Control = Control
    { controlName :: Text
    , controlFails :: Text
    -- ^ the check that must fail
    , controlReason :: Text
    -- ^ what the refusal must say
    , controlReads :: Reads -> Reads
    , controlTx :: Reads -> ConwayTx -> ConwayTx
    , controlDeadline :: Reads -> Maybe Word64 -> Maybe Word64
    -- ^ the deadline the bundle records for the violated transaction
    }

controls :: [Control]
controls =
    [ onTransaction "fee-zero" "minimum-fee" "fee below the minimum" (\_ tx -> tx & bodyTxL . feeTxBodyL .~ Coin 0)
    , onTransaction "integrity-dropped" "script-integrity" "the stated hash is not the recomputed one" (\_ tx -> tx & bodyTxL . scriptIntegrityHashTxBodyL .~ SNothing)
    , onTransaction "placeholder-budget" "execution-budget" "a redeemer carries the placeholder budget" (\_ tx -> tx & witsTxL . rdmrsTxWitsL %~ \(Redeemers m) -> Redeemers (Map.map (\(d, _) -> (d, ExUnits 0 0)) m))
    , onTransaction "budget-over-limit" "execution-budget" "total budget over the transaction limit" $ \chain tx ->
        let ExUnits limitMemory _ = readParams chain ^. ppMaxTxExUnitsL
         in tx & witsTxL . rdmrsTxWitsL %~ \(Redeemers m) -> Redeemers (Map.map (\(d, _) -> (d, ExUnits (limitMemory + 1) 1)) m)
    , onTransaction "collateral-dropped" "collateral" "no collateral input" (\_ tx -> tx & bodyTxL . collateralInputsTxBodyL .~ Set.empty)
    , onTransaction "fee-plus-one" "balance" "inputs differ from outputs, fee and treasury donation in lovelace" (\_ tx -> tx & bodyTxL . feeTxBodyL %~ \(Coin c) -> Coin (c + 1))
    , onTransaction "donation-added" "balance" "inputs differ from outputs, fee and treasury donation in lovelace" (\_ tx -> tx & bodyTxL . treasuryDonationTxBodyL %~ \(Coin c) -> Coin (c + 1))
    , onTransaction "input-invented" "inputs-resolved" "unresolved:" $ \_ tx ->
        tx
            & bodyTxL . inputsTxBodyL %~ \ins -> case Set.toList ins of
                TxIn producer _ : _ -> Set.insert (TxIn producer (mkTxIxPartial 65000)) ins
                [] -> ins
    , -- the bound and the recorded deadline agree and the bound is the tip: only the comparison with the tip is violated
      (onTransaction "validity-expired" "validity" "upper bound is not after the tip" $ \chain tx -> tx & bodyTxL . vldtTxBodyL %~ \(ValidityInterval lower _) -> ValidityInterval lower (SJust (readTipSlot chain)))
        { controlDeadline = \chain _ -> let SlotNo tip = readTipSlot chain in Just tip
        }
    , -- the body is untouched and the bundle records another deadline: only the agreement is violated
      (onTransaction "deadline-disagrees" "validity" "upper bound is not the bundle's deadline" (\_ tx -> tx))
        { controlDeadline = \_ deadline -> fmap (+ 1) deadline
        }
    , onTransaction "no-upper-bound" "validity" "no upper bound" (\_ tx -> tx & bodyTxL . vldtTxBodyL %~ \(ValidityInterval lower _) -> ValidityInterval lower SNothing)
    , onReads "size-limit-lowered" "signed-size" "signed size over the limit" (\chain -> chain{readParams = readParams chain & ppMaxTxSizeL .~ 1000})
    , onReads "payer-unknown" "payer" "no spent input is the payer's" (\chain -> chain{readPayer = []})
    , onReads "outputs-unproved" "inputs-unspent" "no proof that a chain output is unspent" (\chain -> chain{readUnspent = Set.empty})
    , onReads "outputs-reported-spent" "inputs-unspent" "the provider reports it spent" (\chain -> chain{readSpent = Map.keysSet (readOutputs chain), readUnspent = Set.empty})
    ]
  where
    onTransaction name check reason change = Control name check reason id change (\_ deadline -> deadline)
    onReads name check reason change = Control name check reason change (\_ tx -> tx) (\_ deadline -> deadline)

{- | What the provider's own count of forwarded submissions must show before anything is signed: as many as before the command ran, both after the staging
and the inspection and again after every refusal probe, immediately before the wallet signs. The reasons it does not.
-}
preSigningCountRefusals :: Int -> Int -> Int -> [Text]
preSigningCountRefusals before staged signing =
    ["a submission was forwarded between the start of the command and the end of its staging and inspection" | staged /= before]
        <> ["a submission was forwarded between the start of the command and the moment before signing, after the refusal probes" | signing /= before]

-- | What the count must show after Singular's submit: the count before signing plus exactly the number of bodies of the bundle. The reasons it does not.
postSubmitCountRefusals :: Int -> Int -> Int -> [Text]
postSubmitCountRefusals signing after bodies =
    ["the submissions forwarded since signing are not exactly the number of bodies of the bundle" | after /= signing + bodies]

{- | Singular's ledger horizon of a body built at a tip, for a chain whose epochs are all @epochLength@ slots from slot 0 (the facade devnet; the pinned history gives the
anchor, here it is the multiple of the epoch's length): the slot @tip + horizonSlots@ (@horizonSlots = ceil (3k\/f)@) is projected, and the horizon is the first slot of the
epoch AFTER the one that holds it, except that when the projected slot IS the first slot of its epoch the horizon is that slot itself. Singular's rule, pinned revision,
@local-services\/Singular\/Registry\/NetworkTime.hs:352-383@ (@ledgerHorizon@; the equality branch is lines 368-372); the body's upper bound is then
@horizon - 1@ (@capValidityUpper@, @NetworkTime.hs:386-412@, with the one hour of @lib\/Singular\/State\/Assemble.hs:239-251@ far beyond it on this chain).
-}
ledgerHorizonSlot :: Integer -> Integer -> Integer -> Integer
ledgerHorizonSlot epochLength horizonSlots tip
    | future == anchor = anchor
    | otherwise = anchor + epochLength
  where
    future = tip + horizonSlots
    anchor = (future `div` epochLength) * epochLength

{- | Whether a body built at this tip gets the long bound: the horizon lies beyond the end of the epoch the tip is in. Not a phase written by hand: the strict result of
'ledgerHorizonSlot', so the equality case (the projected slot is exactly the next epoch's first slot, phase @epochLength - horizonSlots@) is the SHORT one, and the first
long phase is @epochLength - horizonSlots + 1@ (471 at 500 slots with @ceil (3k\/f) = 30@).
-}
stagesLongBound :: Integer -> Integer -> Integer -> Bool
stagesLongBound epochLength horizonSlots tip = ledgerHorizonSlot epochLength horizonSlots tip > (tip `div` epochLength + 1) * epochLength

{- | What the validity window of a staged bundle must show before anything is signed. One integral deadline is bound to each staged body identity before any bound is
reduced to a minimum: the bundle's bodies are the expected ones (each with the hexadecimal identity and the deadline the bundle records, which Singular proves against the
body), and the receipt must state, for the body at the same position, that same identity and one finite integral upper bound equal to the deadline the bundle records. A
missing, non-numeric, fractional, negative, out-of-range, unmatched or partial entry is a refusal naming its body, never a skipped row; the nearest bound is then judged
against the tip and the slots the rest of the step needs. Arguments: the bundle's bodies, the receipt's bodies (see 'receiptStatedBodies'), the tip slot, the needed slots.
The reasons the window does not hold.
-}
windowRefusals :: [(Text, Maybe Word64)] -> [(Maybe Text, Maybe Integer)] -> Integer -> Integer -> [Text]
windowRefusals bundleBodies receiptBodies tip needed =
    ["the bundle holds no body" | null bundleBodies]
        <> ["the receipt states " <> shown (length receiptBodies) <> " bodies for a bundle of " <> shown (length bundleBodies) | length receiptBodies /= length bundleBodies]
        <> concat
            [ ["body " <> shown position <> ": the receipt names " <> fromMaybe "no identity" receiptIdentity <> ", the bundle " <> identity | receiptIdentity /= Just identity]
                <> ["body " <> shown position <> ": the receipt states no finite integral upper bound" | Nothing <- [stated]]
                <> ["body " <> shown position <> ": the bundle records no deadline" | Nothing <- [recorded]]
                <> ["body " <> shown position <> ": the receipt's bound " <> shown s <> " is not the bundle's deadline " <> shown (toInteger r) | Just s <- [stated], Just r <- [recorded], s /= toInteger r]
            | (position, (identity, recorded), (receiptIdentity, stated)) <- zip3 [1 :: Int ..] bundleBodies receiptBodies
            ]
        <> [ "the nearest upper bound " <> shown nearest <> " leaves " <> shown (nearest - tip) <> " slots after the tip " <> shown tip <> "; needed " <> shown needed
           | (nearest : _) <- [sort [b | (_, Just b) <- receiptBodies]]
           , nearest - tip < needed
           ]
  where
    shown :: (Show a) => a -> Text
    shown = Text.pack . show

{- | The identity and the validity upper bound the receipt of a staged bundle states for each body, in the receipt's order: @bundle.transactions[]@, @identity@ and
@deadline@. An identity that is not text, or a deadline that is not a finite non-negative integer of the slot range (text, a fraction, a negative, null, a number beyond
it), is nothing; a receipt without the list has no body at all. Nothing is dropped: a body without a bound stays in its place, so the count is the receipt's count.
-}
receiptStatedBodies :: Value -> [(Maybe Text, Maybe Integer)]
receiptStatedBodies receipt = case receipt of
    Object o
        | Just (Object bundle) <- KeyMap.lookup "bundle" o
        , Just (Array transactions) <- KeyMap.lookup "transactions" bundle ->
            [(identityOf entry, boundOf entry) | entry <- toList transactions]
    _ -> []
  where
    identityOf (Object entry) | Just (String identity) <- KeyMap.lookup "identity" entry = Just identity
    identityOf _ = Nothing
    boundOf (Object entry) | Just n <- KeyMap.lookup "deadline" entry = case fromJSON n :: Result Word64 of
        Success slot -> Just (toInteger slot)
        Error _ -> Nothing
    boundOf _ = Nothing
