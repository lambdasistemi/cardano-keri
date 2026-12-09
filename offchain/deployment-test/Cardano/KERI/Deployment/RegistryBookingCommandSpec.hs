{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBookingCommandSpec
Description : @ckeri registry register@ and @ckeri registry fold@ over a chain that keeps its outputs

Each command is run whole, over the chain of "Cardano.KERI.Deployment.RegistryBookingChain",
in a directory of its own: what it prints as it goes, what it refuses and at which
boundary, what it leaves alone. The words a refusal is made of are spelled here.
-}
module Cardano.KERI.Deployment.RegistryBookingCommandSpec (spec, Setup (..), withSetup, openerOver, runCaptured, requestText, keyEnvelope, keyAddressText) where

import Cardano.Crypto.DSIGN.Class (deriveVerKeyDSIGN, rawDeserialiseSignKeyDSIGN)
import Cardano.KERI.Deployment.Registry.Chain (Observation (..), Refusal (..), foldWindow)
import Cardano.KERI.Deployment.Registry.Command.Common (parseRequestReference)
import Cardano.KERI.Deployment.Registry.Command.Fold (RegistryFoldSettings (..))
import Cardano.KERI.Deployment.Registry.Command.Register (RegistryRegisterSettings (..), runRegistryRegisterWith)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (writeDeploymentFiles)
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryCommandSpec (capturing)
import Cardano.KERI.Deployment.RegistryDeploySpec (Faults (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (Reached (..), Scripted, receiptField, scriptedWriter, testKeyFile, testPayer, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.BaseTypes (Network (Testnet), TxIx (..))
import Cardano.Ledger.Credential (Credential (..), StakeReference (StakeRefNull))
import Cardano.Ledger.Keys (DSIGN, KeyRole (Payment), VKey (..), hashKey)
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Codec.Binary.Bech32 qualified as Bech32
import Control.Exception (try)
import Control.Monad (forM_)
import Data.Aeson (Value, object, (.=))
import Data.Bifunctor qualified as Bi
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (fromLeft, isLeft, isRight)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf)
import Data.Maybe (isJust)
import Data.Text qualified as T
import Paths_cardano_keri (getDataFileName)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import System.Directory (createDirectory, listDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO (stderr, stdout)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- | A directory with the two files of the deployment, the export, and the settings that name them.
data Setup = Setup
    { setupDirectory :: FilePath
    , setupRegister :: RegistryRegisterSettings
    , setupFold :: RegistryFoldSettings
    }

withSetup :: World -> (Setup -> IO a) -> IO a
withSetup world action = withSystemTempDirectory "registry-booking-command" $ \scratch -> do
    blueprint <- getEnv "KERI_CHECKPOINT_BLUEPRINT"
    export <- getDataFileName "deployment-test/fixtures/kli-export-single.cesr"
    let work = scratch </> "work"
        identityFile = scratch </> "release-identity.json"
        recordFile = scratch </> "reference-outputs.json"
    createDirectory work
    written <-
        writeDeploymentFiles
            identityFile
            recordFile
            (deployedIdentity (worldDeployed world))
            (deployedRecord (worldDeployed world))
    either (fail . show) pure written
    action
        Setup
            { setupDirectory = work
            , setupRegister =
                RegistryRegisterSettings
                    { rgProvider = testProvider 42
                    , rgBlueprint = blueprint
                    , rgSigner = SignerKeyFile testKeyFile
                    , rgConfirmTimeout = Nothing
                    , rgRegistry = worldToken world
                    , rgKliExport = export
                    , rgDeposit = Nothing
                    }
            , setupFold =
                RegistryFoldSettings
                    { rfProvider = testProvider 42
                    , rfBlueprint = blueprint
                    , rfSigner = SignerKeyFile testKeyFile
                    , rfConfirmTimeout = Nothing
                    , rfRegistry = worldToken world
                    , rfPending = []
                    }
            }

-- | The opener over a world, with the payer the command is given and a note of how it was reached.
openerOver :: Faults -> World -> Addr -> IO (Scripted, IO [Reached])
openerOver faults world payer = do
    reached <- newIORef []
    pure
        ( \access use -> do
            modifyIORef' reached (access :)
            use (runtimeOf faults world, payer)
        , reverse <$> readIORef reached
        )

-- | Run an action, and give its exit, what it printed and what it printed as an error.
runCaptured :: IO () -> IO (ExitCode, String, String)
runCaptured action = do
    ((outcome, out), err) <- capturing stderr (capturing stdout (try @ExitCode action))
    pure (fromLeft ExitSuccess outcome, out, err)

-- | What the world's clock charges for each signing through its runtime (RegistryBookingChain, `transactionsOf`).
signingCharge :: Integer
signingCharge = 500

requestText :: TxIn -> String
requestText (TxIn txId (TxIx ix)) = T.unpack (renderTransactionId txId) <> "#" <> show ix

spec :: Spec
spec = describe "#351 ckeri registry register and ckeri registry fold" $ around_ withinOneMinute $ do
    describe "register" $ do
        it "checks the entire claimed protected history before submitting the inception booking" $ do
            world <- newJointWorld 1 1_000
            withSetup world $ \setup -> do
                blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                fixture <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
                bytes <- BS.readFile fixture
                let path = setupDirectory setup </> "history.cesr"
                    settings = (setupRegister setup){rgBlueprint = blueprint, rgKliExport = path}
                (opener, _) <- openerOver noFaults world walletAddress
                initialSubmissions <- submissionsMade world
                -- A partial final attachment cannot certify the claimed tip.
                BS.writeFile path (BS.init bytes)
                (code, _, _) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                code `shouldBe` ExitFailure 1
                submissionsMade world `shouldReturn` initialSubmissions
                receipts <- either fail pure (incompleteHandovers bytes)
                forM_ receipts $ \offered -> do
                    BS.writeFile path offered
                    (refused, _, reason) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                    refused `shouldBe` ExitFailure 1
                    reason `shouldSatisfy` (\message -> "joint-witness" `isInfixOf` message || "receipt-quorum" `isInfixOf` message)
                    submissionsMade world `shouldReturn` initialSubmissions
                BS.writeFile path bytes
                (ok, out, err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) settings)
                (ok, err) `shouldSatisfy` ((== ExitSuccess) . fst)
                receiptField "booking-output" out `shouldSatisfy` isJust
        it "books the premint and the booking, and reports the window, the deadline, the time left, the premint, the booking and its output in the receipt" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                (code, out, _err) <- withCurrentDirectory (setupDirectory setup) (runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup)))
                code `shouldBe` ExitSuccess
                transactions <- accepted world
                let booking = last transactions
                    premint = last (init transactions)
                    txText = T.unpack (renderTransactionId (transactionId booking))
                    premintText = T.unpack (renderTransactionId (transactionId premint))
                    field label = receiptField label out
                -- spelled values: tip slot 10000 of one-second slots from the origin; five slots wide; 90 s to process
                field "validity-interval-slots" `shouldBe` Just "10000..10005"
                field "validity-interval-ms" `shouldBe` Just "1800010000000..1800010005000"
                field "deadline-ms" `shouldBe` Just "1800010095000"
                -- the window leaves 94900 ms; the premint and the booking's budget discovery are each signed through the runtime and the world charges
                -- a signing 500 ms of its clock. The booking's final signing belongs to Singular's submit core and follows the report, so it is not charged.
                field "time-left-ms" `shouldBe` Just (show (94_900 - 2 * signingCharge :: Integer))
                field "premint-transaction" `shouldBe` Just premintText
                field "proof-output" `shouldBe` Just (premintText <> "#0")
                field "booking-transaction" `shouldBe` Just txText
                field "booking-output" `shouldBe` Just (txText <> "#0")
                -- it says what it cannot see
                fmap ("cannot see a terminal key or another pending booking" `isInfixOf`) (field "note") `shouldBe` Just True
                fmap ("the fold is where a duplicate is stopped" `isInfixOf`) (field "note") `shouldBe` Just True
                -- it reached the write as it was told, and left nothing in its directory
                reached <- reachedBy
                map reachedSigner reached `shouldBe` [SignerKeyFile testKeyFile]
                map reachedProvider reached `shouldBe` [testProvider 42]
                map reachedPayer reached `shouldBe` [testPayer]
                map reachedTimeout reached `shouldBe` [Nothing]
                map reachedToken reached `shouldBe` [worldToken world]
                listDirectory (setupDirectory setup) >>= (`shouldBe` [])
        it "refuses an identity already registered here by name, before any transaction, as the command's refusal" $ do
            world <- newWorld 1_000
            export <- loadExport "kli-export-single.cesr"
            plantCheckpoint world (keyOf export)
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults world walletAddress
                sent0 <- submissionsMade world
                (code, out, _err) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup))
                code `shouldBe` exitCodeOf ClientRefusal
                out `shouldSatisfy` ("already registered in this registry" `isInfixOf`)
                out `shouldSatisfy` ("nothing was submitted; nothing was spent" `isInfixOf`)
                out `shouldSatisfy` ("refused by the command, before any transaction" `isInfixOf`)
                submissionsMade world >>= (`shouldBe` sent0)
        it "says which boundary refused a transaction: the local evaluation of it" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, _) <- openerOver noFaults{distortEvaluation = \_ _ -> mempty} world walletAddress
                (code, out, _) <- runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup))
                code `shouldBe` exitCodeOf ClientRefusal
                out `shouldSatisfy` ("refused by the local evaluation of the transaction" `isInfixOf`)
        it "refuses an export it cannot read, by name, before the node is reached" $ do
            world <- newWorld 1_000
            withSetup world $ \setup -> do
                (opener, reachedBy) <- openerOver noFaults world walletAddress
                (code, _, err) <-
                    runCaptured (runRegistryRegisterWith (worldResolver world) (scriptedWriter opener) (setupRegister setup){rgKliExport = setupDirectory setup </> "missing.cesr"})
                code `shouldBe` ExitFailure 1
                err `shouldSatisfy` ("kli-export-invalid" `isInfixOf`)
                reachedBy >>= (`shouldBe` [])

    describe "the window of a fold, from what the chain's clock and tip show" $ do
        let origin = 1_800_000_000_000 :: Integer
            observation tip slotMs horizon clock =
                Observation
                    { obsTipSlot = SlotNo tip
                    , obsTipStartMs = origin + toInteger tip * slotMs
                    , obsSlotLengthMs = slotMs
                    , obsClockMs = clock
                    , obsHorizonSlot = SlotNo horizon
                    }
        it "refuses a clock beyond the forecast as no interval yet, W4: the forecast, the tip start and the slot length are exact" $ do
            let observed = observation 10_000 1_000 10_003 (origin + 10_004_100)
            foldWindow observed 5_000 (origin + 10_095_000)
                `shouldBe` Left (NoIntervalYet (origin + 10_095_000) (origin + 10_004_100))
        it "keeps a clock conflict and an established expiry under a short forecast: W2 and W1, not W4" $ do
            -- tip 10000, the clock far beyond the forecast, the deadline just after the tip's start
            let observed = observation 10_000 1_000 10_003 (origin + 10_600_100)
            foldWindow observed 5_000 (origin + 10_000_050)
                `shouldBe` Left (TimeEvidenceConflicts (origin + 10_600_100) (origin + 10_000_050) (origin + 10_000_000))
            -- the chain has reached the deadline: the tip's slot starts at it
            foldWindow observed 5_000 (origin + 10_000_000) `shouldBe` Left (DeadlineReached (origin + 10_000_000))
        it "keeps exact slot boundaries for a clock far ahead of an old tip that the chain's interpreter converts" $
            forM_ [1_000, 700, 250] $ \slotMs -> do
                let clock = origin + 10_601 * slotMs + 100
                    observed = observation 10_000 slotMs 1_010_601 clock
                -- a tip so old and a clock so far ahead: the plan starts in the clock's slot
                case foldWindow observed (5 * slotMs) (origin + 10_695 * slotMs) of
                    Right plan -> lowerSlot plan `shouldBe` SlotNo 10_601
                    Left refusal -> expectationFailure ("not a plan: " <> show refusal)
        it "takes a request reference only with an index a transaction can have" $ do
            let transaction = concat (replicate 32 "ab")
            parseRequestReference (transaction <> "#0") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65535") `shouldSatisfy` isRight
            parseRequestReference (transaction <> "#65536") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#-1") `shouldSatisfy` isLeft
            parseRequestReference (transaction <> "#4294967296") `shouldSatisfy` isLeft

-- | A payment signing key in the shape the key files have: a throwaway used only by tests.
keyEnvelope :: Value
keyEnvelope =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("582083c69e0facc37e938558a50b4335f0ca9855857bb5625f583a68464f54496bde" :: String)
        ]

-- | The testnet address of that key.
keyAddress :: Addr
keyAddress =
    case convertFromBase Base16 (B8.pack "83c69e0facc37e938558a50b4335f0ca9855857bb5625f583a68464f54496bde") :: Either String BS.ByteString of
        Left failure -> error ("test key: " <> failure)
        Right bytes -> case rawDeserialiseSignKeyDSIGN @DSIGN bytes of
            Nothing -> error "test key: not an Ed25519 signing key"
            Just signingKey ->
                Addr Testnet (KeyHashObj (hashKey (VKey (deriveVerKeyDSIGN signingKey) :: VKey Payment))) StakeRefNull

-- | The testnet address of that key, as the commands take it.
keyAddressText :: T.Text
keyAddressText =
    either (error . ("test address: " <>)) id $ do
        hrp <- Bi.first show (Bech32.humanReadablePartFromText "addr_test")
        Bi.first show (Bech32.encode hrp (Bech32.dataPartFromBytes (serialiseAddr keyAddress)))
