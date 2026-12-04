{- |
Module      : Cardano.KERI.Deployment.BundleInspectionSpec
Description : The inspection's refusals, one at a time, each beside a passing companion.

Small transactions are built here (no scripts, a fee the parameters allow, a balance that holds), so that every check but the one a case is about
passes: the case names the check and the reason it must give. A refusal is never accepted for another reason than the one named.
-}
module Cardano.KERI.Deployment.BundleInspectionSpec (spec) where

import Cardano.Crypto.DSIGN.Class (rawDeserialiseVerKeyDSIGN)
import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.Deployment.BundleInspection
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (ExUnits (..))
import Cardano.Ledger.Api (
    bodyTxL,
    feeTxBodyL,
    inputsTxBodyL,
    mkBasicTx,
    mkBasicTxBody,
    mkBasicTxOut,
    outputsTxBodyL,
    ppMaxTxSizeL,
    referenceInputsTxBodyL,
    treasuryDonationTxBodyL,
    txIdTx,
    vldtTxBodyL,
 )
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), mkTxIxPartial)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, TxOut, emptyPParams)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Keys (VKey (..), hashKey)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.Slot (SlotNo (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Tx.Ledger (ConwayTx)
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Word (Word64, Word8)
import Lens.Micro ((&), (.~), (^.))
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

payer :: Addr
payer =
    let vk = fromMaybe (error "verification key") (rawDeserialiseVerKeyDSIGN (BS.replicate 32 9))
     in Addr Testnet (KeyHashObj (hashKey (VKey vk))) StakeRefNull

output :: Integer -> TxOut ConwayEra
output ada = mkBasicTxOut payer (MaryValue (Coin ada) mempty)

chainRef :: Word8 -> TxIn
chainRef n = TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "hash") (hashFromBytes (BS.replicate 32 n))))) (mkTxIxPartial 0)

params :: PParams ConwayEra
params = emptyPParams & ppMaxTxSizeL .~ 16384 & ppMaxTxExUnitsL .~ ExUnits 14_000_000 10_000_000_000

tip :: Word64
tip = 100

chainValue :: Integer
chainValue = 50_000_000

fee :: Integer
fee = 1_000_000

-- | A transaction that spends the named outputs (worth @inValue@ together), references others, pays everything else to the payer, and ends at a slot.
transaction :: [TxIn] -> [TxIn] -> Integer -> Word64 -> ConwayTx
transaction spends references inValue upper =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.fromList spends
            & referenceInputsTxBodyL .~ Set.fromList references
            & outputsTxBodyL .~ StrictSeq.fromList [output (inValue - fee)]
            & feeTxBodyL .~ Coin fee
            & vldtTxBodyL .~ ValidityInterval SNothing (SJust (SlotNo upper))
        )

-- | A transaction that spends one output and gives part of it to the treasury, paying the rest to the payer: the shape of a fold.
donating :: TxIn -> Integer -> Integer -> ConwayTx -> ConwayTx
donating spend inValue donation base =
    base
        & bodyTxL . inputsTxBodyL .~ Set.fromList [spend]
        & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList [output (inValue - fee - donation)]
        & bodyTxL . treasuryDonationTxBodyL .~ Coin donation

-- | The output a transaction creates (its only one) and what it is worth.
created :: ConwayTx -> TxIn
created tx = TxIn (txIdTx tx) (mkTxIxPartial 0)

-- | The reads of a chain that holds these outputs, each proved unspent by the provider.
chain :: [TxIn] -> Reads
chain held =
    Reads
        { readParams = params
        , readTipSlot = SlotNo tip
        , readOutputs = Map.fromList [(i, output chainValue) | i <- held]
        , readSpent = mempty
        , readUnspent = Set.fromList held
        , readPayer = [payer]
        }

-- | A transaction of a bundle, valid until the slot, with the same slot as its recorded deadline.
entry :: ConwayTx -> (Maybe Word64, Either String ConwayTx)
entry tx = (Just (upperOf tx), Right tx)
  where
    upperOf t = case t ^. bodyTxL . vldtTxBodyL of
        ValidityInterval _ (SJust (SlotNo n)) -> n
        _ -> 0

-- | The only report of a bundle of one transaction.
only :: [TransactionReport] -> TransactionReport
only [report] = report
only reports = error ("expected one report, found " <> show (length reports))

finding :: Text -> TransactionReport -> Finding
finding name report = case [f | f <- reportFindings report, findingName f == name] of
    f : _ -> f
    [] -> error ("no finding " <> Text.unpack name)

failedChecks :: TransactionReport -> [Text]
failedChecks report = [findingName f | f <- reportFindings report, findingVerdict f == Failed]

refusedFor :: Text -> Text -> TransactionReport -> Bool
refusedFor name reason report = findingVerdict f == Failed && reason `Text.isInfixOf` findingDetail f
  where
    f = finding name report

spec :: Spec
spec = do
    let c1 = chainRef 1
        c2 = chainRef 2
        endsLater = tip + 100
        spendC1 = transaction [c1] [] chainValue endsLater
    describe "an output the chain holds is unspent only when the provider's row says so" $ do
        it "refuses an output the provider's answer does not mention, for that reason" $ do
            let report = only $ inspectDecoded ((chain [c1]){readUnspent = mempty}) [entry spendC1]
            failedChecks report `shouldBe` ["inputs-unspent"]
            report `shouldSatisfy` refusedFor "inputs-unspent" "no proof that a chain output is unspent"
        it "refuses an output the provider reports spent, for that reason" $ do
            let report = only $ inspectDecoded ((chain [c1]){readUnspent = mempty, readSpent = Set.fromList [c1]}) [entry spendC1]
            failedChecks report `shouldBe` ["inputs-unspent"]
            report `shouldSatisfy` refusedFor "inputs-unspent" "the provider reports it spent"
        it "accepts the output when the provider's row proves it unspent (the companion)" $ do
            let report = only $ inspectDecoded (chain [c1]) [entry spendC1]
            failedChecks report `shouldBe` []
    describe "what an earlier transaction of the bundle spent is gone for the later ones" $ do
        let first = spendC1
            outFirst = created first
            secondOnFirst = transaction [outFirst] [] (chainValue - fee) endsLater
        it "refuses a later body that spends the same output again, for that reason" $ do
            let again = transaction [c1] [] chainValue (endsLater + 1)
                reports = inspectDecoded (chain [c1]) [entry first, entry again]
            map failedChecks reports `shouldBe` [[], ["inputs-unspent"]]
            (reports !! 1) `shouldSatisfy` refusedFor "inputs-unspent" "already spent by transaction 1"
        it "accepts a later body that spends another output of the chain (the companion)" $ do
            let other = transaction [c2] [] chainValue (endsLater + 1)
                reports = inspectDecoded (chain [c1, c2]) [entry first, entry other]
            map failedChecks reports `shouldBe` [[], []]
        it "accepts a later body that spends what the earlier one created: valid earlier outputs stay (the companion)" $ do
            let reports = inspectDecoded (chain [c1]) [entry first, entry secondOnFirst]
            map failedChecks reports `shouldBe` [[], []]
        it "refuses a third body that spends what the second already spent, for that reason" $ do
            let third = transaction [outFirst] [] (chainValue - fee) (endsLater + 2)
                reports = inspectDecoded (chain [c1]) [entry first, entry secondOnFirst, entry third]
            map failedChecks reports `shouldBe` [[], [], ["inputs-unspent"]]
            (reports !! 2) `shouldSatisfy` refusedFor "inputs-unspent" "already spent by transaction 2"
        it "refuses a body that only references an output an earlier one spent, for that reason" $ do
            let pointer = transaction [c2] [c1] chainValue (endsLater + 1)
                reports = inspectDecoded (chain [c1, c2]) [entry first, entry pointer]
            map failedChecks reports `shouldBe` [[], ["inputs-unspent"]]
            (reports !! 1) `shouldSatisfy` refusedFor "inputs-unspent" "already spent by transaction 1"
        it "accepts a third body that spends what the second only referenced: a reference input does not consume (the companion)" $ do
            let second = transaction [c2] [outFirst] chainValue (endsLater + 1)
                third = transaction [outFirst] [] (chainValue - fee) (endsLater + 2)
                reports = inspectDecoded (chain [c1, c2]) [entry first, entry second, entry third]
            map failedChecks reports `shouldBe` [[], [], []]
    describe "the provider's submission counts around one external step" $ do
        it "accepts a count that stays put until signing and rises by exactly the bodies after the submit (the companion)" $ do
            preSigningCountRefusals 9 9 9 `shouldBe` []
            postSubmitCountRefusals 9 11 2 `shouldBe` []
        it "refuses a submission forwarded during staging and inspection, for that reason" $ do
            preSigningCountRefusals 9 10 10 `shouldSatisfy` any (Text.isInfixOf "end of its staging and inspection")
        it "refuses a submission forwarded during the refusal probes, after the first sample, for that reason" $ do
            let refusals = preSigningCountRefusals 9 9 10
            refusals `shouldSatisfy` any (Text.isInfixOf "after the refusal probes")
            refusals `shouldSatisfy` (not . any (Text.isInfixOf "end of its staging and inspection"))
        it "refuses a submit that forwarded more or fewer submissions than the bundle has bodies, for that reason" $ do
            postSubmitCountRefusals 9 12 2 `shouldSatisfy` any (Text.isInfixOf "not exactly the number of bodies")
            postSubmitCountRefusals 9 10 2 `shouldSatisfy` any (Text.isInfixOf "not exactly the number of bodies")
    describe "the balance counts the treasury donation a body states" $ do
        let donated = donating c1 chainValue 1_000_000 spendC1
        it "accepts a body whose inputs pay its outputs, its fee and its treasury donation (the shape of a fold)" $ do
            let report = only $ inspectDecoded (chain [c1]) [entry donated]
            failedChecks report `shouldBe` []
        it "refuses a donation the inputs do not cover, for that reason" $ do
            let unbalanced = donated & bodyTxL . outputsTxBodyL .~ StrictSeq.fromList [output (chainValue - fee)]
                report = only $ inspectDecoded (chain [c1]) [entry unbalanced]
            failedChecks report `shouldBe` ["balance"]
            report `shouldSatisfy` refusedFor "balance" "inputs differ from outputs, fee and treasury donation in lovelace"
    describe "the validity bound is compared with the tip on its own" $ do
        it "refuses a bound that is not after the tip while it equals the bundle's deadline, for that reason only" $ do
            let report = only $ inspectDecoded (chain [c1]) [entry (transaction [c1] [] chainValue tip)]
            failedChecks report `shouldBe` ["validity"]
            report `shouldSatisfy` refusedFor "validity" "upper bound is not after the tip"
            findingDetail (finding "validity" report) `shouldSatisfy` (not . Text.isInfixOf "upper bound is not the bundle's deadline")
        it "accepts a bound one slot after the tip that equals the deadline (the companion)" $ do
            let report = only $ inspectDecoded (chain [c1]) [entry (transaction [c1] [] chainValue (tip + 1))]
            failedChecks report `shouldBe` []
        it "refuses a bound after the tip that is not the bundle's deadline, for that reason only" $ do
            let tx = transaction [c1] [] chainValue endsLater
                report = only $ inspectDecoded (chain [c1]) [(Just (endsLater + 1), Right tx)]
            failedChecks report `shouldBe` ["validity"]
            report `shouldSatisfy` refusedFor "validity" "upper bound is not the bundle's deadline"
            findingDetail (finding "validity" report) `shouldSatisfy` (not . Text.isInfixOf "upper bound is not after the tip")
