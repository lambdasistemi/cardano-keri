{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.StagingWindowSpec
Description : The violations a bundle file can carry are refused by @singular bundle-check@'s own checks; the window and the counts of a staged bundle are judged as they must be.

The controls are applied to a small bundle whose transactions pass every check (no scripts, a fee the parameters allow, a balance that holds), and the
bundle that results is judged by the very function @singular bundle-check@ judges a bundle with: the control's check must be among the failed ones at the
violated position, and the bundle before the violation must pass. A control whose violation needs a script (an integrity hash, a redeemer, collateral)
cannot be judged without a chain whose scripts are evaluated: it is shown to change exactly what it names, and the journeys that stage a real bundle
judge it against the chain. The window and the counts are judged from the numbers the journeys gather.
-}
module Cardano.KERI.Deployment.StagingWindowSpec (spec) where

import Cardano.Crypto.DSIGN.Class (rawDeserialiseVerKeyDSIGN)
import Cardano.Crypto.Hash.Class (hashFromBytes)
import Cardano.KERI.Deployment.BundleControl (Control (..), applicablePosition, applyControl, controls)
import Cardano.KERI.Deployment.StagingWindow
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), ExUnits (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api (
    bodyTxL,
    collateralInputsTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    mkBasicTx,
    mkBasicTxBody,
    mkBasicTxOut,
    outputsTxBodyL,
    ppMaxTxSizeL,
    rdmrsTxWitsL,
    scriptIntegrityHashTxBodyL,
    txIdTx,
    vldtTxBodyL,
    witsTxL,
 )
import Cardano.Ledger.Api.PParams (ppTxFeeFixedL)
import Cardano.Ledger.Api.Scripts.Data qualified as Ledger
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), mkTxIxPartial)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams, TxOut, emptyPParams)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Keys (VKey (..), hashKey)
import Cardano.Ledger.Mary.Value (MaryValue (..))
import Cardano.Ledger.Slot (SlotNo (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Tx.Ledger (ConwayTx)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), Producer (..), bodyDeadline, bodyIdentity, checkBundle, decodeBundle, encodeBundle)
import Cardano.Wallet.Tools.Ledger.Envelope (decodeTransactionEnvelope, transactionEnvelope)
import Control.Exception (try)
import Control.Monad (forM_, when)
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.Either (fromRight)
import Data.Foldable (toList)
import Data.IORef (modifyIORef, newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf, nub, sort)
import Data.List.NonEmpty (NonEmpty (..))
import Data.List.NonEmpty qualified as NE
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as Text
import Data.Vector (fromList)
import Data.Word (Word64, Word8)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.CLI.FlagGroup (signerAddress)
import Singular.Registry.BundleInspection (ChainView (..), Finding (..), Report (..), TransactionReport (..), Verdict (..), checkNames, inspectBundle)
import Singular.Registry.Wallet (bech32Address)
import System.IO.Error (ioeGetErrorString)
import Test.Hspec (Spec, describe, it, shouldBe, shouldReturn, shouldSatisfy)

payer :: Addr
payer =
    let vk = fromMaybe (error "verification key") (rawDeserialiseVerKeyDSIGN (BS.replicate 32 9))
     in Addr Testnet (KeyHashObj (hashKey (VKey vk))) StakeRefNull

output :: Integer -> TxOut ConwayEra
output ada = mkBasicTxOut payer (MaryValue (Coin ada) mempty)

-- | The output of the chain the examples name by a number: the first output of the transaction 'funding' makes under it.
chainRef :: Word8 -> TxIn
chainRef n = TxIn (txIdTx (funding n)) (mkTxIxPartial 0)

-- | The transaction of the chain that made the output of that number, holding 'chainValue'.
funding :: Word8 -> ConwayTx
funding n =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.singleton (TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "hash") (hashFromBytes (BS.replicate 32 n))))) (mkTxIxPartial 0))
            & outputsTxBodyL .~ StrictSeq.fromList [output chainValue]
        )

-- | Parameters that make a fee of zero too low and let the small transactions below pass every check.
params :: PParams ConwayEra
params = emptyPParams & ppMaxTxSizeL .~ 16384 & ppMaxTxExUnitsL .~ ExUnits 14_000_000 10_000_000_000 & ppTxFeeFixedL .~ Coin 100_000

tip :: Word64
tip = 100

chainValue :: Integer
chainValue = 50_000_000

fee :: Integer
fee = 1_000_000

-- | A transaction that spends the named outputs, pays all but the fee to the payer, and ends at a slot.
transaction :: [TxIn] -> Integer -> Word64 -> ConwayTx
transaction spends inValue upper =
    mkBasicTx
        ( mkBasicTxBody
            & inputsTxBodyL .~ Set.fromList spends
            & outputsTxBodyL .~ StrictSeq.fromList [output (inValue - fee)]
            & feeTxBodyL .~ Coin fee
            & vldtTxBodyL .~ ValidityInterval SNothing (SJust (SlotNo upper))
        )

-- | The bundle a command would write for these transactions: each recorded as the bundle's writer records it, and of version 2, with the producers of the outputs they use.
bundleOf :: [ConwayTx] -> Bundle
bundleOf txs =
    Bundle
        { bundleCommand = "registry test"
        , bundleNetworkMagic = 42
        , bundleStateToken = Nothing
        , bundleSigners = Text.pack (bech32Address payer) :| []
        , bundleProducers = Just [Producer (bodyIdentity producer) (transactionEnvelope producer) | producer <- map funding [1 .. 3], txIdTx producer `Set.member` usedBy]
        , bundleTransactions =
            NE.fromList
                [ BundleTransaction
                    { bundleTxIdentity = bodyIdentity tx
                    , bundleTxEnvelope = transactionEnvelope tx
                    , bundleTxDeadline = bodyDeadline tx
                    , bundleTxEffects = []
                    }
                | tx <- txs
                ]
        }
  where
    usedBy = Set.fromList [producer | tx <- txs, TxIn producer _ <- Set.toList (tx ^. bodyTxL . inputsTxBodyL <> tx ^. bodyTxL . collateralInputsTxBodyL)]

-- | What the chain tells of the output the transactions spend: the parameters, the tip, the payer and that output live.
viewOf :: Bundle -> ChainView
viewOf bundle =
    ChainView
        { viewParams = params
        , viewTipSlot = SlotNo tip
        , viewOutputs = Map.fromList [(chainRef 1, output chainValue)]
        , viewGone = mempty
        , viewPayers = fromRight [] (traverse (signerAddress (bundleNetworkMagic bundle)) (toList (bundleSigners bundle)))
        , viewReads = []
        }

failedAt :: Int -> Report -> [Text]
failedAt position report = [findingName f | f <- reportFindings (reportTransactions report !! (position - 1)), findingVerdict f == Failed]

controlNamed :: Text -> Control
controlNamed name = case [c | c <- controls, controlName c == name] of
    c : _ -> c
    [] -> error ("no control " <> Text.unpack name)

-- | A transaction with what the script-bound controls act on: a redeemer, collateral and an integrity hash.
scripted :: ConwayTx
scripted =
    transaction [chainRef 1] chainValue (tip + 100)
        & bodyTxL . collateralInputsTxBodyL .~ Set.fromList [chainRef 2]
        & bodyTxL . scriptIntegrityHashTxBodyL .~ SJust (unsafeMakeSafeHash (fromMaybe (error "hash") (hashFromBytes (BS.replicate 32 7))))
        & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.fromList [(ConwaySpending (AsIx 0), (Ledger.Data (PLC.I 0), ExUnits 5 5))])

spec :: Spec
spec = do
    let plain = bundleOf [transaction [chainRef 1] chainValue (tip + 100)]
        unscripted = ["fee-zero", "fee-plus-one", "donation-added", "input-invented", "validity-expired", "deadline-disagrees", "no-upper-bound", "payer-unknown"]
        scriptBound = ["integrity-dropped", "placeholder-budget", "budget-over-limit", "collateral-dropped"]
    describe "the controls" $ do
        it "are at least ten, each named once, each refused by one of the ten checks of singular bundle-check" $ do
            length controls `shouldSatisfy` (>= 10)
            map controlName controls `shouldBe` nub (map controlName controls)
            sort (map controlName controls) `shouldBe` sort (unscripted <> scriptBound)
            map controlFails controls `shouldSatisfy` all (`elem` checkNames)
        it "pass nothing by themselves: the bundle they violate passes every check (the companion)" $
            failedAt 1 (inspectBundle (viewOf plain) plain) `shouldBe` []
        it "act on a bundle of version 2 whose producers resolve what it uses (the companion)" $ do
            checkBundle plain `shouldBe` Right ()
            checkBundle (bundleOf [scripted]) `shouldBe` Right ()
            bundleProducers plain `shouldSatisfy` maybe False ((== 1) . length)
        forM_ unscripted $ \name ->
            it (Text.unpack name <> ": the violated bundle fails the check it names at the violated position, and the bundle before it passes") $ do
                let control = controlNamed name
                    second = transaction [chainRef 3] chainValue (tip + 101)
                    bundle = bundleOf [transaction [chainRef 1] chainValue (tip + 100), second]
                    view = (viewOf bundle){viewOutputs = Map.fromList [(chainRef 1, output chainValue), (chainRef 3, output chainValue)]}
                position <- either (fail . show) pure (applicablePosition control bundle)
                violated <- either (fail . show) pure (applyControl control position bundle)
                let before = inspectBundle view bundle
                    after = inspectBundle (view{viewPayers = fromRight [] (traverse (signerAddress (bundleNetworkMagic violated)) (toList (bundleSigners violated)))}) violated
                position `shouldBe` 1
                failedAt position before `shouldBe` []
                failedAt position after `shouldSatisfy` elem (controlFails control)
        it "is written as a bundle file that reads back as the violated bundle, the identity it records untouched" $ do
            let control = controlNamed "fee-zero"
                bundle = bundleOf [transaction [chainRef 1] chainValue (tip + 100)]
            violated <- either (fail . show) pure (applyControl control 1 bundle)
            decodeBundle (encodeBundle violated) `shouldBe` Right violated
            fmap bundleTxIdentity (toList (bundleTransactions violated)) `shouldBe` fmap bundleTxIdentity (toList (bundleTransactions bundle))
            fmap (fmap (\tx -> tx ^. bodyTxL . feeTxBodyL) . decodeTransactionEnvelope . bundleTxEnvelope) (toList (bundleTransactions violated)) `shouldBe` [Right (Coin 0)]
        it "name no transaction of a bundle without scripts for the script-bound controls: they are refused, not applied to nothing" $
            forM_ scriptBound $
                \name -> applicablePosition (controlNamed name) plain `shouldSatisfy` either (const True) (const False)
        forM_ scriptBound $ \name ->
            it (Text.unpack name <> ": changes the one thing it names of a transaction with a redeemer, collateral and an integrity hash") $ do
                let control = controlNamed name
                    bundle = bundleOf [scripted]
                position <- either (fail . show) pure (applicablePosition control bundle)
                violated <- either (fail . show) pure (applyControl control position bundle)
                changed <- either (fail . show) pure (decodeTransactionEnvelope (bundleTxEnvelope (NE.head (bundleTransactions violated))))
                let redeemerUnits tx = let Redeemers m = tx ^. witsTxL . rdmrsTxWitsL in map snd (Map.elems m)
                    units = redeemerUnits changed
                case name of
                    "integrity-dropped" -> (changed ^. bodyTxL . scriptIntegrityHashTxBodyL) `shouldBe` SNothing
                    "placeholder-budget" -> units `shouldBe` [ExUnits 0 0]
                    "budget-over-limit" -> units `shouldSatisfy` all (\(ExUnits memory steps) -> memory > 14_000_000 && steps > 10_000_000_000)
                    _ -> (changed ^. bodyTxL . collateralInputsTxBodyL) `shouldBe` mempty
                -- and only that: the rest of the body is as it was
                (changed ^. bodyTxL . inputsTxBodyL, changed ^. bodyTxL . feeTxBodyL) `shouldBe` (scripted ^. bodyTxL . inputsTxBodyL, scripted ^. bodyTxL . feeTxBodyL)

    describe "the provider's submission counts around one external step" $ do
        it "accepts a count that stays put until signing and rises by exactly the bodies after the submit (the companion)" $ do
            preSigningCountRefusals 9 9 9 `shouldBe` []
            postSubmitCountRefusals 9 11 2 `shouldBe` []
        it "refuses a submission forwarded during staging and inspection, for that reason" $ do
            preSigningCountRefusals 9 10 10 `shouldSatisfy` any (Text.isInfixOf "end of its staging and check")
        it "refuses a submission forwarded during the refusal probes, after the first sample, for that reason" $ do
            let refusals = preSigningCountRefusals 9 9 10
            refusals `shouldSatisfy` any (Text.isInfixOf "after the refusal probes")
            refusals `shouldSatisfy` (not . any (Text.isInfixOf "end of its staging and check"))
        it "refuses a submit that forwarded more or fewer submissions than the bundle has bodies, for that reason" $ do
            postSubmitCountRefusals 9 12 2 `shouldSatisfy` any (Text.isInfixOf "not exactly the number of bodies")
            postSubmitCountRefusals 9 10 2 `shouldSatisfy` any (Text.isInfixOf "not exactly the number of bodies")
    describe "the validity window of a staged bundle before anything is signed" $ do
        let identityOf n = Text.pack (replicate 63 '0' <> show (n :: Int))
            bundleDeadlinesOf deadlines = [(identityOf n, d) | (n, d) <- zip [1 ..] deadlines]
            receiptOf bounds = [(Just (identityOf n), b) | (n, b) <- zip [1 ..] bounds]
            refused fragment reasons = reasons `shouldSatisfy` any (Text.isInfixOf fragment)
            nine = replicate 9
            window bundleDeadlines receiptBounds = windowRefusals (bundleDeadlinesOf bundleDeadlines) (receiptOf receiptBounds)
        it "accepts nine finite bounds bound to the bundle's identities that leave the needed slots after the tip (the companion)" $
            window (nine (Just 2499)) (nine (Just 2499)) 1994 96 `shouldBe` []
        it "refuses a receipt with one body's bound missing, for that reason, while the generous others would pass" $ do
            let stated = Just 2499 : Nothing : replicate 7 (Just 2499)
            refused "body 2: the receipt states no finite integral upper bound" (window (nine (Just 2499)) stated 1994 96)
            window (nine (Just 2499)) (map (const (Just 2499)) stated) 1994 96 `shouldBe` []
        it "refuses a receipt that states fewer or more bodies than the bundle holds, and one with none, for that reason" $ do
            refused "the receipt states 8 bodies for a bundle of 9" (window (nine (Just 2499)) (replicate 8 (Just 2499)) 1994 96)
            refused "the receipt states 10 bodies for a bundle of 9" (window (nine (Just 2499)) (replicate 10 (Just 2499)) 1994 96)
            refused "the receipt states 0 bodies" (window (nine (Just 2499)) [] 1994 96)
            refused "the bundle holds no body" (window [] [] 1994 96)
        it "refuses a bound whose identity is not the bundle's body at that position, for that reason" $ do
            refused "body 1: the receipt names no identity" (windowRefusals (bundleDeadlinesOf [Just 2499]) [(Nothing, Just 2499)] 1994 96)
            refused "body 2: the receipt names" (windowRefusals (bundleDeadlinesOf (nine (Just 2499))) (swapFirstTwo (receiptOf (nine (Just 2499)))) 1994 96)
        it "refuses a bound the bundle does not record, and a bound that is not the bundle's deadline, each for its own reason" $ do
            refused "body 1: the bundle records no deadline" (window [Nothing] [Just 2499] 1994 96)
            refused "body 1: the receipt's bound 2499 is not the bundle's deadline 2498" (window [Just 2498] [Just 2499] 1994 96)
        it "refuses a window that leaves fewer slots than the rest of the step needs, naming the numbers, and accepts the exact fit" $ do
            refused "the nearest upper bound 2499 leaves 95 slots after the tip 2404; needed 96" (window (nine (Just 2499)) (nine (Just 2499)) 2404 96)
            window (nine (Just 2499)) (nine (Just 2499)) 2403 96 `shouldBe` []
        it "judges the nearest bound of the bodies, not the first" $
            refused "the nearest upper bound 2499 leaves 5 slots" (window [Just 9999, Just 2499, Just 9999] [Just 9999, Just 2499, Just 9999] 2494 36)
        it "sorts a window into holding, short (the one kind a new staging cures) and refused, keeping every reason" $ do
            let verdict bundleDeadlines receiptBounds = windowVerdict (bundleDeadlinesOf bundleDeadlines) (receiptOf receiptBounds)
            verdict (nine (Just 2499)) (nine (Just 2499)) 1994 96 `shouldBe` WindowHolds
            -- the measured runs: the bound passed before signing, and a bound not yet passed but too near
            verdict (nine (Just 6499)) (nine (Just 6499)) 6761 36 `shouldSatisfy` isShort 6499
            verdict (nine (Just 3999)) (nine (Just 3999)) 4032 56 `shouldSatisfy` isShort 3999
            verdict (nine (Just 6499)) (nine (Just 6499)) 6480 36 `shouldSatisfy` isShort 6499
            -- the nearest bound is the one named, not the first
            verdict [Just 9999, Just 2499, Just 9999] [Just 9999, Just 2499, Just 9999] 2494 36 `shouldSatisfy` isShort 2499
            -- a receipt that disagrees with its bundle is refused, also beside a short window, and no reason is lost
            let stated = Just 2499 : Nothing : replicate 7 (Just 2499)
            verdict (nine (Just 2499)) stated 2494 36 `shouldSatisfy` isRefusedFor ["body 2: the receipt states no finite integral upper bound", "the nearest upper bound 2499 leaves 5 slots"]
            verdict (nine (Just 2499)) (replicate 8 (Just 2499)) 1994 36 `shouldSatisfy` isRefusedFor ["the receipt states 8 bodies for a bundle of 9"]
            verdict [Just 2498] [Just 2499] 1994 36 `shouldSatisfy` isRefusedFor ["the receipt's bound 2499 is not the bundle's deadline 2498"]
            -- the reasons are those of windowRefusals, whatever the kind
            forM_ [(nine (Just 6499), nine (Just 6499), 6761), (nine (Just 2499), stated, 2494), ([Just 2498], [Just 2499], 1994)] $ \(deadlines, bounds, atTip) ->
                case verdict deadlines bounds atTip 36 of
                    WindowHolds -> window deadlines bounds atTip 36 `shouldBe` []
                    WindowShort _ reason -> window deadlines bounds atTip 36 `shouldBe` [reason]
                    WindowRefused reasons -> window deadlines bounds atTip 36 `shouldBe` reasons
        it "stages again after a short window while an attempt remains, once the tip is at the refused bundle's nearest bound, and never after another refusal" $ do
            maxStagingAttempts `shouldBe` 3
            map (\attempt -> restageAfter attempt (WindowShort 6499 "short")) [1 .. 4] `shouldBe` [RestageAfterSlot 6499, RestageAfterSlot 6499, NoRestage, NoRestage]
            map (\attempt -> restageAfter attempt (WindowRefused ["body 2: the receipt states no finite integral upper bound"])) [1 .. 3] `shouldBe` [NoRestage, NoRestage, NoRestage]
            restageAfter 1 WindowHolds `shouldBe` NoRestage
        it "lets a defect that is not the window's fail the attempt at once, beside a short window or a refused one, before any new staging" $ do
            let short = WindowShort 6499 "short"
                witness = "the staged body 1 carries a signing witness before anything was signed"
                counted = "a submission was forwarded between the start of the command and the end of its staging and check"
            -- the same short window stages again when it stands alone, and fails when a defect stands beside it, at every attempt
            attemptOutcome 1 [] short `shouldBe` AttemptStagesAgainAfter 6499
            attemptOutcome 1 [witness] short `shouldBe` AttemptFailsOn [witness]
            attemptOutcome 2 [counted, witness] short `shouldBe` AttemptFailsOn [counted, witness]
            attemptOutcome 3 [witness] short `shouldBe` AttemptFailsOn [witness]
            attemptOutcome 1 [witness] (WindowRefused ["a refusal"]) `shouldBe` AttemptFailsOn [witness]
            attemptOutcome 1 [witness] WindowHolds `shouldBe` AttemptFailsOn [witness]
            -- when nothing else is wrong, the window decides
            attemptOutcome 1 [] WindowHolds `shouldBe` AttemptProceeds
            attemptOutcome 3 [] short `shouldBe` AttemptFailsOnWindow
            attemptOutcome 1 [] (WindowRefused ["a refusal"]) `shouldBe` AttemptFailsOnWindow
        it "gives every exclusive output of a command its own path at each attempt, and nothing else a new name" $ do
            let publish = ["attestation", "publish", "--koios-url", "u", "--attestation-reference-out", "/s/reference.json", "--overlay-out", "/s/overlay.json", "--aid", "x"]
            exclusiveOutputs publish `shouldBe` ["/s/reference.json", "/s/overlay.json"]
            attemptArguments 1 publish `shouldBe` publish
            attemptArguments 2 publish `shouldBe` ["attestation", "publish", "--koios-url", "u", "--attestation-reference-out", "/s/reference.json.attempt-2", "--overlay-out", "/s/overlay.json.attempt-2", "--aid", "x"]
            attemptArguments 3 publish `shouldSatisfy` ((== ["/s/reference.json.attempt-3", "/s/overlay.json.attempt-3"]) . exclusiveOutputs)
            -- an input that names a file, a flag with no value and a value that looks like a flag are left alone
            let mintLine = ["attestation", "mint", "--attestation-reference", "/s/reference.json", "--replies", "/s/r.cesr"]
            exclusiveOutputs mintLine `shouldBe` []
            attemptArguments 2 mintLine `shouldBe` mintLine
            attemptArguments 2 ["x", "--overlay-out"] `shouldBe` ["x", "--overlay-out"]
            map (`attemptPath` "/s/b") [1, 2, 3] `shouldBe` ["/s/b", "/s/b.attempt-2", "/s/b.attempt-3"]
        it "mintLine one identity and bound per body from the receipt, keeping a body without them in its place (partial, non-numeric, fractional, negative, huge)" $ do
            let receipt entries = Object (KeyMap.fromList [("bundle", Object (KeyMap.fromList [("transactions", Array (fromList entries))]))])
                body identity deadline = Object (KeyMap.fromList [("identity", String identity), ("deadline", deadline)])
            receiptStatedBodies (receipt [body "a" (Number 2499), body "b" (Number 2999)]) `shouldBe` [(Just "a", Just 2499), (Just "b", Just 2999)]
            receiptStatedBodies (receipt [body "a" (Number 2499.0), body "b" (Number 24990e-1)]) `shouldBe` [(Just "a", Just 2499), (Just "b", Just 2499)]
            map snd (receiptStatedBodies (receipt [body "a" (Number 2499), Object KeyMap.empty, body "c" Null, body "d" (String "2499"), body "e" (Number 2499.5), body "f" (Number (-1)), body "g" (Number 1e30)])) `shouldBe` [Just 2499, Nothing, Nothing, Nothing, Nothing, Nothing, Nothing]
            map fst (receiptStatedBodies (receipt [Object (KeyMap.fromList [("deadline", Number 1)]), Object (KeyMap.fromList [("identity", Number 3), ("deadline", Number 1)])])) `shouldBe` [Nothing, Nothing]
            receiptStatedBodies (receipt []) `shouldBe` []
            receiptStatedBodies (Object KeyMap.empty) `shouldBe` []
            receiptStatedBodies (Object (KeyMap.fromList [("bundle", Object (KeyMap.fromList [("transactions", String "none")]))])) `shouldBe` []
    describe "the life of a staged body follows Singular's strict horizon rule at the epoch boundary (A-140)" $ do
        -- a chain of 500-slot epochs, k 10, f 1: ceil (3k/f) = 30 (pinned Singular's recorded devnet genesis, offchain/data/network/devnet/shelley-genesis.json)
        let horizon = ledgerHorizonSlot 500 30
            life = stagedLifetime 500 30
        it "reproduces the horizons Singular's own NetworkTimeSpec records for that chain (868 to 1000, 470 to 500, 471 to 1000)" $ do
            horizon 868 `shouldBe` 1000
            horizon 470 `shouldBe` 500
            horizon 471 `shouldBe` 1000
        it "gives the short life up to and including epochLength - ceil (3k/f), and the long one a phase later" $
            map life [469, 470, 471, 499] `shouldBe` [30, 29, 528, 500]
        it "agrees with the bounds the runs observed (tip 1994: 2499; the auditor's tip 1970: 1999, 29 slots)" $ do
            1994 + life 1994 `shouldBe` 2499
            (1970 + life 1970, life 1970) `shouldBe` (1999, 29)
        it "turns the long window on at exactly one phase for every epoch length and horizon, the first past the equality case" $
            and [[p | p <- [0 .. e - 1], stagedLifetime e h p > e - 1 - p] == [e - h + 1 .. e - 1] | e <- [100, 500, 432000], h <- [30, 60], h < e]
                `shouldBe` True
        it "lives 2E - 1 - p slots at a phase past E - h and E - 1 - p up to it, for every epoch length and horizon" $
            and
                [ [stagedLifetime e h (3 * e + p) | p <- [0 .. e - 1]] == [if p > e - h then 2 * e - 1 - p else e - 1 - p | p <- [0 .. e - 1]]
                | e <- [100, 500, 900]
                , h <- [30, 60, 210, 870]
                , h < e
                ]
                `shouldBe` True

    describe "what a step of a journey that signs outside the run is given, on epochs of 900 slots and a forecast of 870" $ do
        -- measured on run 51027059931, eleven staged steps: staging 206 to 631 slots, the bundle check and the four refused copies 161 to 426, signing and handing over at least 55
        let slowestStaging = 631
            slowestInspection = 426
            slowestHandingOver = 55
            bound = 6499
            receipt = [(Just "a", Just bound)]
            bundle = [("a", Just (fromInteger bound :: Word64))]
            needed = sum . map snd
            admitted epochLength horizonSlots = [p | p <- [0 .. epochLength - 1], admitsStaging epochLength horizonSlots (2 * epochLength + p)]
        it "starts at any phase that leaves a body 1,200 slots or more, not only at the first long one" $ do
            minimumStagedLifetime `shouldBe` 1_200
            admitted 900 870 `shouldBe` [31 .. 599]
            (stagedLifetime 900 870 599, stagedLifetime 900 870 600) `shouldBe` (1_200, 1_199)
        it "starts at no phase of the epochs of 500 slots, whose longest life is 708" $
            admitted 500 210 `shouldBe` []
        it "allows the inspection 430 slots and the signing with handing over 60, before the margin, and names each" $ do
            needsAfterStaging `shouldBe` [("inspection", 430), ("signing and handing over", 60), ("margin", 20)]
            needsBeforeSigning `shouldBe` [("signing and handing over", 60), ("margin", 20)]
            map partAllowance [minBound .. maxBound] `shouldBe` [690, 430, 60]
        it "fits the slowest step measured, part by part, from every phase it starts at" $ do
            let fits p =
                    let life = stagedLifetime 900 870 p
                     in life - slowestStaging >= needed needsAfterStaging
                            && life - slowestStaging - slowestInspection >= needed needsBeforeSigning
                            && life - slowestStaging - slowestInspection - slowestHandingOver >= 20
            admitted 900 870 `shouldSatisfy` all fits
            map partAllowance [minBound .. maxBound] `shouldSatisfy` and . zipWith (<=) [slowestStaging, slowestInspection, slowestHandingOver]
        it "judges an inspection of 426 slots inside the allowance, and finds the window closed when too little is left for it after staging" $ do
            -- 200 slots left after staging cannot hold an inspection of 426: the step stages again before it inspects, instead of failing at the signing
            windowVerdict bundle receipt (bound - 200) (needed needsAfterStaging) `shouldSatisfy` isShort bound
        it "still shows a closing window: it holds at the exact fit, closes one slot later, is staged again twice and fails at the last attempt" $ do
            let verdictAt left = windowVerdict bundle receipt (bound - left) (needed needsAfterStaging)
            verdictAt 510 `shouldBe` WindowHolds
            verdictAt 509 `shouldSatisfy` isShort bound
            map (\attempt -> attemptOutcome attempt [] (verdictAt 509)) [1, 2, 3]
                `shouldBe` [AttemptStagesAgainAfter bound, AttemptStagesAgainAfter bound, AttemptFailsOnWindow]
        it "closes before signing too, at the exact fit of the signing, the handing over and the margin" $ do
            let verdictAt left = windowVerdict bundle receipt (bound - left) (needed needsBeforeSigning)
            verdictAt 80 `shouldBe` WindowHolds
            verdictAt 79 `shouldSatisfy` isShort bound

    describe "the line a step prints for each of its parts" $ do
        it "states the slots the part took against the slots it was allowed, and says when it went over" $ do
            partLine "fold, external" Inspection 426 `shouldBe` "fold, external: inspection took 426 slots, allowed 430"
            partLine "fold, external" SigningAndHandingOver 61 `shouldBe` "fold, external: signing and handing over took 61 slots, allowed 60, over the allowance"
            partLine "fold, external" Staging 690 `shouldBe` "fold, external: staging took 690 slots, allowed 690"
        it "is printed for a part that passes and for a part that fails, and the failure is not replaced" $ do
            forM_ [False, True] $ \fails -> do
                tipRef <- newIORef 1_000
                printed <- newIORef []
                let part = do
                        writeIORef tipRef 1_426
                        when fails (ioError (userError "the check refused the bundle"))
                outcome <- try (timedPart (readIORef tipRef) (\line -> modifyIORef printed (<> [line])) "s" Inspection part)
                either (Just . ioeGetErrorString) (const Nothing) outcome
                    `shouldBe` (if fails then Just "the check refused the bundle" else Nothing)
                readIORef printed `shouldReturn` ["s: inspection took 426 slots, allowed 430"]
        it "shows the part's own failure when the tip cannot be read after it, with the time from the clock on its line" $ do
            printed <- newIORef []
            (tipOf, tipGoes) <- tipThatGoes
            let part = tipGoes >> ioError (userError "the check refused the bundle") :: IO ()
            outcome <- try (timedPart tipOf (\line -> modifyIORef printed (<> [line])) "s" Inspection part)
            either (Just . ioeGetErrorString) (const Nothing) outcome `shouldBe` Just "the check refused the bundle"
            readIORef printed >>= (`shouldSatisfy` clockLine)
        it "gives the part's result when only the tip cannot be read after it, with the time from the clock on its line" $ do
            printed <- newIORef []
            (tipOf, tipGoes) <- tipThatGoes
            timedPart tipOf (\line -> modifyIORef printed (<> [line])) "s" Inspection (tipGoes >> pure (7 :: Int)) `shouldReturn` 7
            readIORef printed >>= (`shouldSatisfy` clockLine)
        it "shows the part's own failure when its line cannot be kept" $ do
            let part = ioError (userError "the check refused the bundle") :: IO ()
            outcome <- try (timedPart (pure 1_000) (\_ -> ioError (userError "the evidence directory is gone")) "s" Inspection part)
            either (Just . ioeGetErrorString) (const Nothing) outcome `shouldBe` Just "the check refused the bundle"
        it "prints the part's own time by the clock, without the time a failing tip query took after it" $ do
            seconds <- newIORef (100 :: Double)
            printed <- newIORef []
            let elapse n = modifyIORef seconds (+ n)
                tipOf = elapse 30 >> ioError (userError "chain tip: timed out")
                part = elapse 1 >> ioError (userError "the check refused the bundle") :: IO ()
            outcome <- try (timedPartBy (readIORef seconds) 599 tipOf (\line -> modifyIORef printed (<> [line])) "s" Inspection part)
            either (Just . ioeGetErrorString) (const Nothing) outcome `shouldBe` Just "the check refused the bundle"
            (map (takeWhile (/= ',')) <$> readIORef printed) `shouldReturn` ["s: inspection took 1.0 s by the clock"]
        it "counts from the slot the step was admitted at, without reading the tip again for it" $ do
            reads' <- newIORef (0 :: Int)
            printed <- newIORef []
            let tipOf = modifyIORef reads' (+ 1) >> pure 1_289
            timedPartFrom 599 tipOf (\line -> modifyIORef printed (<> [line])) "s" Staging (pure ())
            readIORef printed `shouldReturn` ["s: staging took 690 slots, allowed 690"]
            readIORef reads' `shouldReturn` 1

-- | A tip that reads 1,000 until the second action is run, and fails from then on, as the node's does when it is going down.
tipThatGoes :: IO (IO Integer, IO ())
tipThatGoes = do
    gone <- newIORef False
    let tipOf = readIORef gone >>= \down -> if down then ioError (userError "chain tip: timed out") else pure 1_000
    pure (tipOf, writeIORef gone True)

-- | One line that states the part's time from the clock, its allowance, and why the tip could not be read.
clockLine :: [String] -> Bool
clockLine = \case
    [line] ->
        "s: inspection took " `isPrefixOf` line
            && all (`isInfixOf` line) [" s by the clock, allowed 430 slots; the chain's tip could not be read: ", "chain tip: timed out"]
    _ -> False

-- | The receipt's first two bodies named in each other's places.
swapFirstTwo :: [a] -> [a]
swapFirstTwo (x : y : rest) = y : x : rest
swapFirstTwo other = other

-- | A short window whose nearest bound is this slot.
isShort :: Integer -> WindowVerdict -> Bool
isShort slot (WindowShort nearest _) = nearest == slot
isShort _ _ = False

-- | A refusal whose reasons, taken together, hold each of these fragments.
isRefusedFor :: [Text] -> WindowVerdict -> Bool
isRefusedFor fragments (WindowRefused reasons) = all (\fragment -> any (Text.isInfixOf fragment) reasons) fragments
isRefusedFor _ _ = False
