{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.AID.FoldGuardSpec
Description : a second registration of a registered AID cannot be folded

The refusal is the builder's own, before any transaction is built: a request
whose key the registry holds is refused by name, wherever the key sits among
the held keys, and a new key is not refused whatever the registry holds.
-}
module Cardano.KERI.AID.FoldGuardSpec (spec) where

import Cardano.KERI.AID.E2E.FoldGuard (
    BookingRefusal (..),
    FoldRefusal (..),
    bookingRefusal,
    foldRefusal,
 )
import Cardano.KERI.AID.E2E.Rejection (ExpiredInterval (..), ExpiredValidityInterval (..), Verdict (..), classifyRejection, consumedInputAlone, expiredInterval, ledgerRejection, refuseExpiry, refuseExpiryBeside, refuseSpentInterval, renderExpiry, retryExpiredWith, retryableExpiry, withoutExpiry)
import Control.Exception (IOException, throwIO, try)
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as B8
import Data.IORef (atomicModifyIORef', newIORef, readIORef)
import Data.List (intercalate)
import Data.Maybe (fromMaybe)
import Test.Hspec (Spec, describe, it, shouldBe)

alice, bob, carol, dave :: ByteString
alice = "EAliceAid"
bob = "EBobAid"
carol = "ECarolAid"
dave = "EDaveAid"

-- | Three identities already registered.
held :: [ByteString]
held = [alice, bob, carol]

spec :: Spec
spec = do
    specFold
    specTerminal
    specBooking
    specRejection
    specExpiry
    specExpiryDecisions

specFold :: Spec
specFold = describe "a second registration of a registered AID cannot be folded" $ do
    it "refuses a key the registry holds, whichever place it has among the held keys" $
        mapM_
            (\key -> foldRefusal held [] key `shouldBe` Just (KeyAlreadyRegistered key))
            held
    it "refuses the only key of a registry of one" $
        foldRefusal [alice] [] alice `shouldBe` Just (KeyAlreadyRegistered alice)
    it "does not refuse a new key, whatever the registry holds" $ do
        foldRefusal held [] dave `shouldBe` Nothing
        foldRefusal [alice] [] bob `shouldBe` Nothing
    it "does not refuse the first key of an empty registry" $
        foldRefusal [] [] alice `shouldBe` Nothing
    it "names the key it refuses" $
        foldRefusal [bob, alice] [] alice `shouldBe` Just (KeyAlreadyRegistered alice)

-- | Two identities whose registrations were terminated.
gone :: [ByteString]
gone = [erin, frank]

erin, frank :: ByteString
erin = "EErinAid"
frank = "EFrankAid"

specTerminal :: Spec
specTerminal = describe "a registration of a terminal key cannot be folded" $ do
    it "refuses a terminal key, whichever place it has among the terminated keys" $
        mapM_
            (\key -> foldRefusal held gone key `shouldBe` Just (KeyIsTerminal key))
            gone
    it "refuses a terminal key of a registry that holds no active key" $
        foldRefusal [] [erin] erin `shouldBe` Just (KeyIsTerminal erin)
    it "still refuses an active key beside terminated ones, and names it as active" $
        foldRefusal held gone bob `shouldBe` Just (KeyAlreadyRegistered bob)
    it "does not refuse a new key beside terminated ones" $
        foldRefusal held gone dave `shouldBe` Nothing

specBooking :: Spec
specBooking = describe "the termination of a key is booked only from a convicted output" $ do
    it "does not refuse a key with a convicted output, whichever place it has among the convicted keys" $
        mapM_ (\key -> bookingRefusal held key `shouldBe` Nothing) held
    it "refuses a key with no convicted output, and names it" $
        bookingRefusal held dave `shouldBe` Just (NoConvictedOutput dave)
    it "refuses every key when no checkpoint is convicted" $
        mapM_ (\key -> bookingRefusal [] key `shouldBe` Just (NoConvictedOutput key)) held
    it "refuses a terminal key, whose active token no convicted output holds" $
        mapM_ (\key -> bookingRefusal held key `shouldBe` Just (NoConvictedOutput key)) gone

-- | A rejection as the node renders it: the inputs that are gone, then the failures that follow.
rejection :: String -> [String] -> String
rejection inputs others =
    "HardForkApplyTxErrFromEra S (Z (WrapApplyTxErr {unwrapApplyTxErr = ConwayApplyTxError ("
        <> "ConwayUtxowFailure (UtxoFailure (BadInputsUTxO (NonEmptySet (fromList ["
        <> inputs
        <> "])))) :| ["
        <> intercalate ", " others
        <> "])}))"

imbalance, translation, redeemer, validityFailure :: String
imbalance =
    "ConwayUtxowFailure (UtxoFailure (ValueNotConservedUTxO Mismatch (RelEQ) {supplied: A, expected: B}))"
translation = translationOf "state"
redeemer = redeemerAt (2 :: Int)
validityFailure =
    "ConwayUtxowFailure (UtxoFailure (OutsideValidityIntervalUTxO (ValidityInterval {}) (SlotNo 9)))"

translationOf :: String -> String
translationOf input =
    "ConwayUtxowFailure (UtxoFailure (UtxosFailure (CollectErrors (BadTranslation (BabbageContextError (AlonzoContextError (TranslationLogicMissingInput ("
        <> input
        <> "))))) :| [])))"

redeemerAt :: Int -> String
redeemerAt index =
    "ConwayUtxowFailure (ExtraRedeemers (ConwaySpending (AsIx {unAsIx = " <> show index <> "}) :| []))"

-- | What a transaction that spends a consumed input is rejected for, and nothing else.
whole :: [String]
whole = [imbalance, translation, redeemer]

specRejection :: Spec
specRejection = describe "a rejection is read as a whole set" $ do
    it "accepts the consumed input and the failures that follow from it, and nothing else" $
        consumedInputAlone "state" 2 (rejection "state" whole) `shouldBe` True
    it "refuses another input" $
        consumedInputAlone "state" 2 (rejection "proof" whole) `shouldBe` False
    it "refuses two inputs" $
        consumedInputAlone "state" 2 (rejection "state,proof" whole) `shouldBe` False
    it "refuses a further failure of another kind" $
        consumedInputAlone "state" 2 (rejection "state" (whole <> [validityFailure])) `shouldBe` False
    it "refuses a different failure in place of one that follows" $
        consumedInputAlone "state" 2 (rejection "state" [imbalance, translation, validityFailure])
            `shouldBe` False
    it "refuses a missing failure" $
        consumedInputAlone "state" 2 (rejection "state" [imbalance, translation]) `shouldBe` False
    it "refuses a translation failure that names another input" $
        consumedInputAlone "state" 2 (rejection "state" [imbalance, translationOf "proof", redeemer])
            `shouldBe` False
    it "refuses a redeemer of another spend" $
        consumedInputAlone "state" 2 (rejection "state" [imbalance, translation, redeemerAt 1])
            `shouldBe` False
    it "refuses a rejection that does not name a consumed input" $
        consumedInputAlone "state" 2 imbalance `shouldBe` False

-- | A ledger rejection as the node reports it, for the one failure given.
renderedRejection :: String -> String
renderedRejection failure =
    "HardForkApplyTxErrFromEra S (S (S (S (S (S (Z (WrapApplyTxErr {unwrapApplyTxErr = ConwayApplyTxError (" <> failure <> " :| [])}))))))"

outsideInterval :: Integer -> Integer -> Integer -> String
outsideInterval lower upper checked =
    "ConwayUtxowFailure (UtxoFailure (OutsideValidityIntervalUTxO (ValidityInterval {invalidBefore = SJust (SlotNo "
        <> show lower
        <> "), invalidHereafter = SJust (SlotNo "
        <> show upper
        <> ")}) (SlotNo "
        <> show checked
        <> ")))"

specExpiry :: Spec
specExpiry = describe "an expired validity interval is told from a domain rejection (#382)" $ do
    it "reads the hosted rejections of #604, #607 and #609 as expiries of the slots they report" $ do
        expiredInterval (renderedRejection (outsideInterval 588 613 635)) `shouldBe` Just (ExpiredInterval 588 613 635)
        expiredInterval (renderedRejection (outsideInterval 589 614 614)) `shouldBe` Just (ExpiredInterval 589 614 614)
        expiredInterval (renderedRejection (outsideInterval 634 659 660)) `shouldBe` Just (ExpiredInterval 634 659 660)
    it "says in the output that it is the ledger's expiry and how late it was" $
        renderExpiry (ExpiredInterval 588 613 635)
            `shouldBe` "LEDGER EXPIRY OF THE VALIDITY INTERVAL, not a domain rejection: interval [588,613) checked at slot 635, 22 slots after its end, 47 slots after it opened"
    it "does not take a transaction checked before its interval, inside it, as an expiry" $ do
        expiredInterval (renderedRejection (outsideInterval 600 625 590)) `shouldBe` Nothing
        expiredInterval (renderedRejection (outsideInterval 600 625 610)) `shouldBe` Nothing
    it "does not take a domain rejection, or an expiry beside another failure, as an expiry" $ do
        expiredInterval (renderedRejection imbalance) `shouldBe` Nothing
        expiredInterval (renderedRejection "ConwayUtxowFailure (UtxoFailure (UtxosFailure (ValidationTagMismatch (IsValid True) (FailedUnexpectedly))))") `shouldBe` Nothing
        expiredInterval (renderedRejection (outsideInterval 588 613 635 <> " :| [" <> imbalance <> "]")) `shouldBe` Nothing

-- | The decisions the harness takes on a rejection, run as they run: the same functions, not a copy.
specExpiryDecisions :: Spec
specExpiryDecisions = describe "the harness retries only a sole confirmed expiry (#382)" $ do
    let sole = B8.pack (renderedRejection (outsideInterval 588 613 635))
        mixed = B8.pack (renderedRejection (outsideInterval 588 613 635 <> " :| [" <> imbalance <> "]"))
        domain = B8.pack (renderedRejection "ConwayUtxowFailure (UtxoFailure (UtxosFailure (ValidationTagMismatch (IsValid True) (FailedUnexpectedly))))")
        consumed = rejection "state" whole
    it "classifies the sole expiry, the expiry beside other failures and a domain refusal apart" $ do
        classifyRejection (B8.unpack sole) `shouldBe` SoleExpiry (ExpiredInterval 588 613 635)
        classifyRejection (B8.unpack mixed) `shouldBe` ExpiryBesideOthers (ExpiredInterval 588 613 635)
        classifyRejection (B8.unpack domain) `shouldBe` NoExpiry
        classifyRejection consumed `shouldBe` NoExpiry
    it "retries the sole expiry only: never an expiry beside other failures, never a refusal of the domain" $ do
        retryableExpiry (SoleExpiry (ExpiredInterval 1 2 3)) `shouldBe` Just (ExpiredInterval 1 2 3)
        retryableExpiry (ExpiryBesideOthers (ExpiredInterval 1 2 3)) `shouldBe` Nothing
        retryableExpiry NoExpiry `shouldBe` Nothing
    it "ledgerRejection throws the sole expiry for a second attempt, and nothing else" $ do
        thrown <- try @ExpiredValidityInterval (ledgerRejection "step" (B8.pack (renderedRejection (outsideInterval 588 613 635))))
        case thrown of
            Left (ExpiredValidityInterval label expiry alone) -> (label, expiry, alone) `shouldBe` ("step", ExpiredInterval 588 613 635, True)
            Right () -> fail "the sole expiry was not thrown"
    it "ledgerRejection fails an expiry beside other failures and a domain refusal as ordinary failures, no second attempt" $ do
        beside <- try @IOException (ledgerRejection "step" (B8.pack (renderedRejection (outsideInterval 588 613 635 <> " :| [" <> imbalance <> "]"))))
        shouldBeFailure beside
        refused <- try @IOException (ledgerRejection "step" (B8.pack (renderedRejection imbalance)))
        shouldBeFailure refused
    it "refuseExpiry throws the sole expiry of a control, and passes anything else to the control's own check" $ do
        alone <- try @ExpiredValidityInterval (refuseExpiry "control" sole)
        either (\(ExpiredValidityInterval _ _ aloneFlag) -> aloneFlag) (const False) alone `shouldBe` True
        besideOthers <- try @ExpiredValidityInterval (refuseExpiry "control" mixed)
        either (const False) (const True) besideOthers `shouldBe` True
        own <- try @ExpiredValidityInterval (refuseExpiry "control" (B8.pack consumed))
        either (\(ExpiredValidityInterval{}) -> False) (const True) own `shouldBe` True
    describe "a control that expects the consumed input alone" $ do
        let consumedFailures = [imbalance, translation, redeemer]
            expected = consumedInputAlone "state" 2
            withExpiryAt position = rejection "state" (take position consumedFailures <> [outsideInterval 588 613 635] <> drop position consumedFailures)
            beside extra = rejection "state" (consumedFailures <> [outsideInterval 588 613 635, extra])
            feeFailure = "ConwayUtxowFailure (UtxoFailure (FeeTooSmallUTxO Mismatch (RelGTEQ) {supplied: 1, expected: 2}))"
        it "takes the expiry out of the failures and finds the consumed input alone left, wherever the expiry sits" $
            mapM_ (\position -> (withoutExpiry (withExpiryAt position) >>= Just . expected) `shouldBe` Just True) [0 .. 3]
        it "runs again for the sole expiry and for the expiry beside exactly the consumed input" $ do
            sole' <- try @ExpiredValidityInterval (refuseExpiryBeside expected "control" sole)
            either (\(ExpiredValidityInterval _ _ aloneFlag) -> aloneFlag) (const False) sole' `shouldBe` True
            mixedConsumed <- try @ExpiredValidityInterval (refuseExpiryBeside expected "control" (B8.pack (withExpiryAt 1)))
            either (\(ExpiredValidityInterval _ _ aloneFlag) -> not aloneFlag) (const False) mixedConsumed `shouldBe` True
        it "does not run again for the expiry beside an unrelated failure: the control's own check fails on it and the failure surfaces" $ do
            unrelated <- try @ExpiredValidityInterval (refuseExpiryBeside expected "control" (B8.pack (beside feeFailure)))
            either (\(ExpiredValidityInterval{}) -> False) (const True) unrelated `shouldBe` True
            expected (fromMaybe "" (withoutExpiry (beside feeFailure))) `shouldBe` False
        it "does not run again for the consumed input alone, its own refusal" $ do
            own <- try @ExpiredValidityInterval (refuseExpiryBeside expected "control" (B8.pack consumed))
            either (\(ExpiredValidityInterval{}) -> False) (const True) own `shouldBe` True
    it "runs a step again over a fresh interval after a sole expiry, and keeps the attempt that was accepted" $ do
        attempts <- newIORef (0 :: Int)
        accepted <-
            retryExpiredWith (\_ -> pure ()) 3 "step" $ do
                n <- atomicModifyIORef' attempts (\k -> (k + 1, k + 1))
                if n < 2 then throwIO (ExpiredValidityInterval "step" (ExpiredInterval 1 2 3) True) else pure ("interval of attempt " <> show n)
        accepted `shouldBe` "interval of attempt 2"
        readIORef attempts >>= (`shouldBe` 2)
    it "does not submit a body whose interval the tip has already reached the end of, and runs the step again" $ do
        let spent tip = try @ExpiredValidityInterval (refuseSpentInterval "step" 1521 1592 tip)
        before <- spent 1591
        either (const False) (const True) before `shouldBe` True
        atEnd <- spent 1592
        either (\(ExpiredValidityInterval label expiry alone) -> (label, expiry, alone)) (const ("", ExpiredInterval 0 0 0, False)) atEnd
            `shouldBe` ("step", ExpiredInterval 1521 1592 1592, True)
        past <- spent 1700
        either (\(ExpiredValidityInterval _ expiry _) -> expiry) (const (ExpiredInterval 0 0 0)) past `shouldBe` ExpiredInterval 1521 1592 1700
        attempts <- newIORef (0 :: Int)
        submitted <- newIORef (0 :: Int)
        _ <-
            retryExpiredWith (\_ -> pure ()) 3 "step" $ do
                n <- atomicModifyIORef' attempts (\k -> (k + 1, k + 1))
                refuseSpentInterval "step" 1521 1592 (if n < 2 then 1593 else 1530)
                atomicModifyIORef' submitted (\k -> (k + 1, ()))
        readIORef attempts >>= (`shouldBe` 2)
        readIORef submitted >>= (`shouldBe` 1)
    it "stops after the attempts it was given, and does not run again for anything else" $ do
        counted <- newIORef (0 :: Int)
        exhausted <-
            try (retryExpiredWith (\_ -> pure ()) 3 "step" (atomicModifyIORef' counted (\k -> (k + 1, ())) >> throwIO (ExpiredValidityInterval "step" (ExpiredInterval 1 2 3) True) :: IO ()))
        either (\(ExpiredValidityInterval{}) -> True) (const False) exhausted `shouldBe` True
        readIORef counted >>= (`shouldBe` 3)
        other <- newIORef (0 :: Int)
        domainFailure <-
            try @IOException (retryExpiredWith (\_ -> pure ()) 3 "step" (atomicModifyIORef' other (\k -> (k + 1, ())) >> ledgerRejection "step" (B8.pack (renderedRejection imbalance))))
        shouldBeFailure domainFailure
        readIORef other >>= (`shouldBe` 1)
  where
    shouldBeFailure :: Either IOException a -> IO ()
    shouldBeFailure = either (const (pure ())) (const (fail "a failure was expected"))
