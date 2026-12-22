{- |
Module      : Cardano.KERI.Deployment.RegistryBudgetSpec
Description : the budget refusal of a booking says which dimension is over, and what the threshold spells only when memory is over

A booking is refused before it is submitted when the units it would declare are over a limit of the transaction. The refusal names
the dimension that is over (memory, steps or both). When the memory dimension is over and the threshold of the event spells a
denominator longer than the limit stated for the operation, the refusal also says what the threshold spells: the decimal digits of
the longest denominator as an integer and the bytes of the longest threshold text as signed (a leading zero lengthens the text and not the
integer). A refusal that is only in steps, a refusal of a threshold within the limit and every other refusal carry no such claim.
-}
module Cardano.KERI.Deployment.RegistryBudgetSpec (spec) where

import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Control.Monad (forM_)
import Data.ByteString.Char8 qualified as BC
import Data.List (isInfixOf)
import Test.Hspec (Spec, describe, expectationFailure, it, shouldBe, shouldSatisfy)

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..), largestDenominatorDigits)
import Cardano.KERI.AID.Checkpoint.ThresholdSpelling (longestThresholdText)
import Cardano.KERI.Deployment.Registry.Advance (AdvanceFailure (..))
import Cardano.KERI.Deployment.Registry.Chain (
    BudgetOver (..),
    DenominatorNote (..),
    SubmitError (..),
    UnderDeclared (..),
    bookingDenominatorLimit,
    budgetDimensions,
    declareUnits,
    explainBudget,
    rotationDenominatorLimit,
    underDeclared,
    withMargin,
 )
import Cardano.KERI.Deployment.Registry.Command.Advance (renderAdvanceFailure)
import Cardano.KERI.Deployment.Registry.Command.Register (renderRegisterFailure)
import Cardano.KERI.Deployment.Registry.Register (RegisterFailure (..))
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Data.ByteString qualified as BS
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)

limits :: ExUnits
limits = ExUnits 16_500_000 10_000_000_000

overMemory, overSteps, overBoth, within :: BudgetOver
overMemory = BudgetOver (ExUnits 17_198_315 5_153_816_182) limits
overSteps = BudgetOver (ExUnits 9_000_000 10_500_000_000) limits
overBoth = BudgetOver (ExUnits 17_000_000 10_500_000_000) limits
within = BudgetOver (ExUnits 1 1) limits

said :: RegisterFailure -> String
said = unlines . renderRegisterFailure

spec :: Spec
spec = describe "the budget refusal of a booking" $ do
    describe "the dimensions that are over" $ do
        it "names memory, steps or both" $ do
            budgetDimensions overMemory `shouldBe` ["memory"]
            budgetDimensions overSteps `shouldBe` ["steps"]
            budgetDimensions overBoth `shouldBe` ["memory", "steps"]
    describe "the digits of a denominator and the bytes of its text" $ do
        it "counts the decimal digits of the longest denominator, in a weight and in a group" $ do
            largestDenominatorDigits (Unweighted 2) `shouldBe` 0
            largestDenominatorDigits (Weighted [[Weight 1 2, Weight 1 (10 ^ (700 :: Int))]]) `shouldBe` 701
            largestDenominatorDigits (Weighted [[GroupWeight (1, 2) [(1, 2), (3, 10 ^ (30 :: Int))]]]) `shouldBe` 31
        it "counts the bytes of the longest threshold text of a signed event, leading zeros and spaces included" $ do
            let event kt nt = BC.pack ("{\"v\":\"KERI10JSON000000_\",\"t\":\"icp\",\"kt\":" <> kt <> ",\"k\":[\"a\"],\"nt\":" <> nt <> ",\"n\":[]}")
                zeros = replicate 600 '0'
            longestThresholdText (event "[\"1\",\"0/9999\"]" "\"0\"") `shouldBe` 6
            longestThresholdText (event ("[\"1\",\"0/" <> zeros <> "9\"]") "\"0\"") `shouldBe` 603
            longestThresholdText (event "\"1\"" ("[[\"1/2\",\"1/" <> "99\"],[\"1\"]]")) `shouldBe` 4
            longestThresholdText (event "2" "\"0\"") `shouldBe` 1
    describe "explaining a budget refusal" $ do
        let note = Just (DenominatorNote 700 700 bookingDenominatorLimit)
        it "adds what the threshold spells when memory is over and the denominator is above the stated limit" $ do
            explainBudget bookingDenominatorLimit 700 700 (BudgetExceeded overMemory Nothing) `shouldBe` BudgetExceeded overMemory note
            explainBudget bookingDenominatorLimit 700 700 (BudgetExceeded overBoth Nothing) `shouldBe` BudgetExceeded overBoth note
        it "adds nothing when only steps are over: no cause is established for it" $
            explainBudget bookingDenominatorLimit 700 700 (BudgetExceeded overSteps Nothing) `shouldBe` BudgetExceeded overSteps Nothing
        it "adds nothing for a denominator at or below the stated limit" $ do
            explainBudget bookingDenominatorLimit bookingDenominatorLimit 700 (BudgetExceeded overMemory Nothing)
                `shouldBe` BudgetExceeded overMemory Nothing
            explainBudget bookingDenominatorLimit 5 5 (BudgetExceeded within Nothing) `shouldBe` BudgetExceeded within Nothing
        it "leaves every other refusal as it was" $ do
            explainBudget bookingDenominatorLimit 700 700 (EvaluationFailed "x") `shouldBe` EvaluationFailed "x"
            explainBudget bookingDenominatorLimit 700 700 (PurposesDiffer "x") `shouldBe` PurposesDiffer "x"
    describe "what the register command says of a booking refused after the premint settled" $ do
        let premintId = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 7))))
            proof = TxIn premintId (TxIx 0)
            after = RegisterAfterPremint premintId proof
        it "gives the dimensions, what the threshold spells with the stated limit, that the booking was not submitted, the settled premint with its fee and the retained proof" $ do
            let out = said (after (BudgetExceeded overMemory (Just (DenominatorNote 700 706 bookingDenominatorLimit))))
            out `shouldSatisfy` ("over in memory" `isInfixOf`)
            out `shouldSatisfy` (not . ("over in memory and steps" `isInfixOf`))
            out `shouldSatisfy` ("700 decimal digits as an integer" `isInfixOf`)
            out `shouldSatisfy` ("706 bytes" `isInfixOf`)
            out `shouldSatisfy` ("above 673 denominator digits is stated as not fitting" `isInfixOf`)
            out `shouldSatisfy` ("the booking was not submitted" `isInfixOf`)
            out `shouldSatisfy` ("the premint of the hash proof settled" `isInfixOf`)
            out `shouldSatisfy` ("its fee is spent" `isInfixOf`)
            out `shouldSatisfy` ("stays with the controller" `isInfixOf`)
            out `shouldSatisfy` (not . ("nothing was spent" `isInfixOf`))
        it "makes no claim about the denominator for a refusal over in steps only" $ do
            let out = said (after (BudgetExceeded overSteps Nothing))
            out `shouldSatisfy` ("over in steps" `isInfixOf`)
            out `shouldSatisfy` (not . ("denominator" `isInfixOf`))
    describe "a refusal before the premint" $
        it "is a refusal of the command that spends nothing" $ do
            let out = said (RegisterTransaction (BudgetExceeded overMemory Nothing))
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
            out `shouldSatisfy` (not . ("the premint of the hash proof settled" `isInfixOf`))
    describe "what the advance command says of a rotation refused for the units it would declare" $ do
        let advanceSaid = unlines . renderAdvanceFailure
        it "gives the dimension, what the threshold spells with the stated limit of a rotation, and that nothing was submitted or spent" $ do
            let out = advanceSaid (AdvanceTransaction (BudgetExceeded overMemory (Just (DenominatorNote 600 600 rotationDenominatorLimit))))
            out `shouldSatisfy` ("over in memory" `isInfixOf`)
            out `shouldSatisfy` ("600 decimal digits as an integer" `isInfixOf`)
            out `shouldSatisfy` ("a rotation above 556 denominator digits is stated as not fitting" `isInfixOf`)
            out `shouldSatisfy` ("the advance was not submitted" `isInfixOf`)
            out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
        it "makes no claim about the denominator for a refusal over in steps only" $ do
            let out = advanceSaid (AdvanceTransaction (BudgetExceeded overSteps Nothing))
            out `shouldSatisfy` ("over in steps" `isInfixOf`)
            out `shouldSatisfy` (not . ("denominator" `isInfixOf`))
    declaredUnitsWithinTheLimit
    underDeclaredPurposes

-- | The purposes of the tables, told apart by a number.
type Measured = Map.Map Int ExUnits

{- | The units a transaction declares: the measured ones plus a tenth, brought down so the total stays within the limits of a
transaction when the measured units fit, in each dimension on its own. Every expected value is spelled out here.
-}
declaredUnitsWithinTheLimit :: Spec
declaredUnitsWithinTheLimit = describe "the units a transaction declares, against the limits of a transaction" $ do
    let measured :: [(Int, ExUnits)] -> Measured
        measured = Map.fromList
        declares = declareUnits limits . measured
        total = foldr (\(ExUnits a b) (ExUnits c d) -> ExUnits (a + c) (b + d)) (ExUnits 0 0) . Map.elems
    it "adds the whole margin of a tenth when the declared total is within the limits" $
        declares [(1, ExUnits 1_000_000 400_000_000), (2, ExUnits 2_000_000 100)]
            `shouldBe` Right (Map.fromList [(1, ExUnits 1_100_000 440_000_000), (2, ExUnits 2_200_000 110)])
    it "brings the margin of a booking measured at 15,050,000 memory down to what the limit leaves, and no further" $
        -- the GLEIF Root's inception: the margin would be 1,505,000 and the limit leaves 1,450,000
        declares [(0, ExUnits 15_050_000 3_000_000_000)]
            `shouldBe` Right (Map.fromList [(0, ExUnits 16_500_000 3_300_000_000)])
    it "declares exactly the measured units when they fill a limit, in one dimension or both" $ do
        declares [(0, ExUnits 16_500_000 1_000)] `shouldBe` Right (Map.fromList [(0, ExUnits 16_500_000 1_100)])
        declares [(0, ExUnits 1_000 10_000_000_000)] `shouldBe` Right (Map.fromList [(0, ExUnits 1_100 10_000_000_000)])
        declares [(0, ExUnits 16_500_000 10_000_000_000)] `shouldBe` Right (Map.fromList [(0, ExUnits 16_500_000 10_000_000_000)])
    it "shares what the limit leaves among the purposes in proportion to their margins" $ do
        -- 8,000,000 each: margins of 800,000 each, 500,000 left
        declares [(1, ExUnits 8_000_000 1_000), (2, ExUnits 8_000_000 1_000)]
            `shouldBe` Right (Map.fromList [(1, ExUnits 8_250_000 1_100), (2, ExUnits 8_250_000 1_100)])
        -- 15,000,000 and 1,000,000: margins of 1,500,000 and 100,000 against the 500,000 left
        declares [(1, ExUnits 15_000_000 1_000), (2, ExUnits 1_000_000 1_000)]
            `shouldBe` Right (Map.fromList [(1, ExUnits 15_468_750 1_100), (2, ExUnits 1_031_250 1_100)])
    it "brings down the dimension that would cross and leaves the other with its whole margin" $ do
        declares [(1, ExUnits 15_050_000 4_000_000_000), (2, ExUnits 100_000 3_000_000_000)]
            `shouldBe` Right
                ( Map.fromList
                    [ (1, ExUnits 16_391_089 4_400_000_000)
                    , (2, ExUnits 108_910 3_300_000_000)
                    ]
                )
    it "keeps every purpose at or above its measured units, at or below the whole margin, and the total within the limits"
        $ forM_
            [ [(1, ExUnits m1 s1), (2, ExUnits m2 s2), (3, ExUnits m3 s3)]
            | (m1, m2, m3) <- [(1, 1, 1), (5_000_000, 5_000_000, 5_000_000), (14_000_000, 1_000_000, 1_500_000), (16_499_997, 1, 2)]
            , (s1, s2, s3) <- [(1, 2, 3), (3_000_000_000, 3_000_000_000, 3_000_000_000), (9_000_000_000, 500_000_000, 500_000_000)]
            ]
        $ \cases' -> case declares cases' of
            Left refusal -> expectationFailure ("refused though the measured units fit: " <> show (cases', refusal))
            Right declared -> do
                Map.keys declared `shouldBe` map fst cases'
                forM_ cases' $ \(purpose, units@(ExUnits m s)) -> do
                    let ExUnits dm ds = declared Map.! purpose
                        ExUnits wm ws = withMargin units
                    (dm >= m, ds >= s, dm <= wm, ds <= ws) `shouldBe` (True, True, True, True)
                let ExUnits tm ts = total declared
                (tm <= 16_500_000, ts <= 10_000_000_000) `shouldBe` (True, True)
    it "refuses units that do not fit, as it always has: the units the margin would make and the limits, in the dimensions that are over" $ do
        declares [(0, ExUnits 16_500_001 100)]
            `shouldBe` Left (BudgetOver (ExUnits 18_150_002 110) limits)
        declares [(0, ExUnits 100 10_000_000_001)]
            `shouldBe` Left (BudgetOver (ExUnits 110 11_000_000_002) limits)
        declares [(1, ExUnits 9_000_000 1_000), (2, ExUnits 7_500_001 1_000)]
            `shouldBe` Left (BudgetOver (ExUnits 18_150_002 2_200) limits)

-- | The purposes that need more than the transaction declares for them, named with both quantities.
underDeclaredPurposes :: Spec
underDeclaredPurposes = describe "the purposes a transaction declares too little for" $ do
    let declared = Map.fromList [(1 :: Int, ExUnits 1_100_000 440_000_000), (2, ExUnits 2_200_000 880_000_000)]
    it "names none when every purpose needs what it declares or less" $ do
        underDeclared declared declared `shouldBe` []
        underDeclared declared (Map.fromList [(1, ExUnits 1 1), (2, ExUnits 2_200_000 880_000_000)]) `shouldBe` []
    it "names a purpose that needs one more memory than it declares, with what it needs and what it declares" $
        underDeclared declared (Map.fromList [(1, ExUnits 1_000_000 400_000_000), (2, ExUnits 2_200_001 880_000_000)])
            `shouldBe` [UnderDeclared 2 (ExUnits 2_200_001 880_000_000) (ExUnits 2_200_000 880_000_000)]
    it "names a purpose that needs more steps only" $
        underDeclared declared (Map.fromList [(1, ExUnits 1_100_000 440_000_001), (2, ExUnits 1 1)])
            `shouldBe` [UnderDeclared 1 (ExUnits 1_100_000 440_000_001) (ExUnits 1_100_000 440_000_000)]
    it "names every purpose that needs more, in the order of the purposes" $
        underDeclared declared (Map.fromList [(1, ExUnits 2_000_000 1), (2, ExUnits 1 900_000_000)])
            `shouldBe` [ UnderDeclared 1 (ExUnits 2_000_000 1) (ExUnits 1_100_000 440_000_000)
                       , UnderDeclared 2 (ExUnits 1 900_000_000) (ExUnits 2_200_000 880_000_000)
                       ]
