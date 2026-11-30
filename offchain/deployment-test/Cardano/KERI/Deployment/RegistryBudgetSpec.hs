{- |
Module      : Cardano.KERI.Deployment.RegistryBudgetSpec
Description : the memory-budget refusal of a long denominator is said in the user's terms; every other budget refusal is as it was

A transaction whose threshold spells a denominator of more digits than its operation was measured to fit (a booking: 673, a
rotation: 558, whole transactions on the local chain, A-016) and that the memory budget refuses is refused with the length
of the denominator, the measured limit and that nothing of it was submitted or spent. A refusal of the budget of a transaction
whose denominator is no longer than that, or any other refusal, is not touched.
-}
module Cardano.KERI.Deployment.RegistryBudgetSpec (spec) where

import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..), largestDenominatorDigits)
import Cardano.KERI.Deployment.RegistryBookingCommand (renderRegisterFailure)
import Cardano.KERI.Deployment.RegistryChain (
    SubmitError (..),
    bookingDenominatorLimit,
    explainBudget,
    rotationDenominatorLimit,
 )
import Cardano.KERI.Deployment.RegistryRegister (RegisterFailure (..))
import Data.List (isInfixOf)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "the memory-budget refusal of a long denominator" $ do
    describe "the digits of a denominator" $ do
        it "counts the longest denominator of the weights and of the members of a group" $ do
            largestDenominatorDigits (Unweighted 2) `shouldBe` 0
            largestDenominatorDigits (Weighted [[Weight 1 2, Weight 1 (10 ^ (700 :: Int))]]) `shouldBe` 701
            largestDenominatorDigits (Weighted [[Group (1, 2) [(1, 2), (3, 10 ^ (30 :: Int))]]]) `shouldBe` 31
    describe "explaining a budget refusal" $ do
        it "names the denominator above the measured limit of the operation" $ do
            explainBudget bookingDenominatorLimit 700 (BudgetExceeded "units")
                `shouldBe` BudgetExceededByDenominator 700 bookingDenominatorLimit "units"
            explainBudget rotationDenominatorLimit 559 (BudgetExceeded "units")
                `shouldBe` BudgetExceededByDenominator 559 rotationDenominatorLimit "units"
        it "leaves the refusal of a transaction whose denominator is no longer than the limit as it was" $ do
            explainBudget bookingDenominatorLimit bookingDenominatorLimit (BudgetExceeded "units") `shouldBe` BudgetExceeded "units"
            explainBudget bookingDenominatorLimit 5 (BudgetExceeded "units") `shouldBe` BudgetExceeded "units"
        it "leaves every other refusal as it was, whatever the denominator" $ do
            explainBudget bookingDenominatorLimit 700 (EvaluationFailed "x") `shouldBe` EvaluationFailed "x"
            explainBudget bookingDenominatorLimit 700 (PurposesDiffer "x") `shouldBe` PurposesDiffer "x"
    describe "what the register command says" $ do
        let premint = RegisterTransaction
            said = unlines . renderRegisterFailure
        it "gives the reason, the measured limit and that the booking was not submitted" $ do
            let out = said (RegisterTransaction (BudgetExceededByDenominator 700 bookingDenominatorLimit "total 1"))
            out `shouldSatisfy` ("because of the length of a denominator" `isInfixOf`)
            out `shouldSatisfy` ("700 digits" `isInfixOf`)
            out `shouldSatisfy` ("longest measured to fit this operation is 673 digits" `isInfixOf`)
            out `shouldSatisfy` ("was not submitted" `isInfixOf`)
        it "says the generic refusal of the budget as it did" $ do
            let out = said (premint (BudgetExceeded "total 1"))
            out `shouldSatisfy` ("budget-exceeded: " `isInfixOf`)
            out `shouldSatisfy` (not . ("denominator" `isInfixOf`))
