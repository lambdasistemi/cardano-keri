{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryVaultRecoverySpec
Description : a provider drops a submission of a vault write, and the commands of the recovery page finish it

The write is a deploy signed from a vault against a loopback provider that drops the submissions named here. What follows is taken from the recovery page
(@KERI_RECOVERY_PAGE@): the command lines of its block are run by the built @ckeri@ (@KERI_CKERI_EXE@) in their order, with the page's placeholders replaced by
this run's values and nothing added, and the passphrase typed at the terminal as a person types it. The block must hold exactly check, sign and submit in that order; the submit is run again after a lost answer, as
the page says. A step left out of the page is a step left out of the run.
-}
module Cardano.KERI.Deployment.RegistryVaultRecoverySpec (spec) where

import Cardano.KERI.Deployment.RegistryValidityEndSpec (devnet500)
import Cardano.KERI.Deployment.RegistryVaultDeployExpirySpec (deployThrough, recordedProvider)
import Cardano.KERI.Deployment.RegistryVaultSpec (Ran (..), Wiring (..), descriptorHolding, keyA, rightPassphrase, runBuilt, sealed, vaultFileIn, withVariable)
import Cardano.KERI.Deployment.TestNetworkTime (writeTimeSource)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Binary (DecoderError, decCBOR, decodeFullAnnotator)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Wallet.Tools.Ledger.Bundle (Bundle (..), BundleTransaction (..), decodeBundle, renderBundleRefusal)
import Control.Monad (forM_)
import Data.Aeson (Key, Object, Value (..), decodeStrict', encode, object, (.=))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef)
import Data.List (isPrefixOf, isSuffixOf)
import Data.Maybe (fromMaybe, isJust)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Testing.FakeService (Scene, Seen (..), respond, withFakeService)
import System.Directory (createDirectory, listDirectory, removeFile, renameFile)
import System.Environment (lookupEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

spec :: Spec
spec = do
    saysWhetherItsRegistryExists
    describe "a write signed in the run from a vault, one of whose submissions the provider drops (#921)" $ do
        -- the first submission is the run's own; the third is the second one of the recovery, after one transaction has reached the chain
        it "is finished by the commands of the recovery page: every transaction of the saved bundle is sent, each once" $
            afterADroppedRun [1, 3] $ \dropped -> do
                (check, sign, submit) <- threeCommands dropped
                succeeds dropped check
                succeeds dropped sign
                submitsAfterALostAnswer dropped submit
                everyTransactionSentOnce dropped
        it "is finished when one witness file is already there and the others are not: the files are moved away and the bundle signed again" $
            afterADroppedRun [1] $ \dropped -> do
                (check, sign, submit) <- threeCommands dropped
                -- an earlier try that left the first witness only
                succeeds dropped sign
                let beside = takeDirectory (droppedBundle dropped)
                    witnesses = [beside </> T.unpack identity <> ".witness" | identity <- identitiesOf dropped]
                mapM_ removeFile (drop 1 witnesses)
                succeeds dropped check
                refused <- run dropped sign
                ranStatus refused `shouldNotBe` ExitSuccess
                (ranStdout refused <> ranScreen refused) `shouldContain` "the witness file already exists"
                -- going on to submit is refused before anything is sent: the other witnesses are not there
                early <- run dropped submit
                ranStatus early `shouldBe` ExitFailure 10
                readIORef (droppedAccepted dropped) >>= (`shouldBe` [])
                -- what the page says: move every witness file beside the bundle elsewhere and sign the whole bundle again
                createDirectory (beside </> "set-aside")
                left <- filter (".witness" `isSuffixOf`) <$> listDirectory beside
                mapM_ (\name -> renameFile (beside </> name) (beside </> "set-aside" </> name)) left
                succeeds dropped sign
                succeeds dropped submit
                everyTransactionSentOnce dropped
  where
    threeCommands dropped = do
        commands <- pageCommands (droppedValues dropped)
        let value name = fromMaybe name (lookup name (droppedValues dropped))
            bundle = value "<BUNDLE_FILE>"
            expected =
                [ ["wallet", "bundle", "check", bundle]
                , ["wallet", "sign", bundle, "--signing-key-vault", value "<SIGNER_VAULT>"]
                , ["wallet", "submit", bundle, "--koios-url", value "<PROVIDER_URL>", "--network-magic", value "<MAGIC>"]
                ]
        -- the page's block holds exactly these three commands, in this order: check, sign, submit
        commands `shouldBe` expected
        case commands of
            [check, sign, submit] -> pure (check, sign, submit)
            _ -> fail "the recovery page does not give three commands"
    run dropped arguments = runBuilt ErrorOnTerminal [] arguments (Just rightPassphrase) (droppedDirectory dropped)
    succeeds dropped arguments = run dropped arguments >>= succeeded arguments
    succeeded arguments ran =
        (arguments, ranStatus ran, ranStdout ran <> ranScreen ran) `shouldSatisfy` (\(_, status, _) -> status == ExitSuccess)
    submitsAfterALostAnswer dropped submit = do
        first <- run dropped submit
        (ranStatus first, ranStdout first <> ranScreen first) `shouldSatisfy` ((== ExitFailure 15) . fst)
        succeeds dropped submit
    everyTransactionSentOnce dropped = do
        sent <- readIORef (droppedAccepted dropped)
        reverse (map fst sent) `shouldBe` identitiesOf dropped

-- | A deploy signed from a vault as the packaged command runs it, stopped before anything is sent or while its batch is sent.
saysWhetherItsRegistryExists :: Spec
saysWhetherItsRegistryExists =
    describe "#920 a vault deploy that stops before or while its batch is sent says whether its registry exists" $ do
        forM_ [("does not hold", nothingHeld, ClientRefusal), ("cannot give", unreachable, NodeUnavailable)] $ \(cannot, answer, stopped) ->
            it ("says no registry was created when the provider " <> cannot <> " the transaction that funded the wallet, and nothing is signed or sent") $ do
                -- the submitter starts by asking which network the provider serves; the last read of transactions before that is the one for
                -- the transactions that made what the batch spends
                (_, _, control) <- stoppedDeploy [1] (const Nothing)
                let producerRead = length (filter (== "/tx_cbor") (takeWhile (/= "/genesis") control))
                control `shouldContain` ["/genesis"]
                (code, receipt, asked) <- stoppedDeploy [] (\number -> if number == producerRead then Just answer else Nothing)
                textOf "reason" receipt `shouldContain` "the bundle's transactions use"
                code `shouldBe` exitCodeOf stopped
                filter (== "/submittx") asked `shouldBe` []
                KeyMap.lookup "registryCreation" receipt `shouldBe` Just (String "not-created")
                map (`KeyMap.lookup` receipt) ["stateToken", "registry", "statusCommand", "submissions"] `shouldBe` [Nothing, Nothing, Nothing, Nothing]
        it "says the registry may exist when the answer for the creation, the tenth submission, is lost" $ do
            (code, receipt, asked) <- stoppedDeploy [10] (const Nothing)
            code `shouldNotBe` ExitSuccess
            length (filter (== "/submittx") asked) `shouldBe` 10
            KeyMap.lookup "registryCreation" receipt `shouldBe` Just (String "unknown")
            map (isJust . (`KeyMap.lookup` receipt)) ["stateToken", "registry", "statusCommand"] `shouldBe` [True, True, True]
        it "says no registry was created when the answer for the first publication is lost, since the creation was never sent" $ do
            (code, receipt, asked) <- stoppedDeploy [1] (const Nothing)
            code `shouldNotBe` ExitSuccess
            length (filter (== "/submittx") asked) `shouldBe` 1
            KeyMap.lookup "registryCreation" receipt `shouldBe` Just (String "not-created")
            KeyMap.lookup "stateToken" receipt `shouldBe` Nothing
  where
    textOf key receipt = case KeyMap.lookup key receipt of
        Just (String said) -> T.unpack said
        other -> show other
    nothingHeld _ _ = respond 200 [("content-type", "application/json")] "[]"
    unreachable _ _ = respond 503 [] "the archive could not be reached"

{- | A deploy signed from a vault against the provider that drops the submissions of these numbers, its reads of transactions answered otherwise
where one is named by its number: its exit, its receipt and the paths it asked for.
-}
stoppedDeploy :: [Int] -> (Int -> Maybe Scene) -> IO (ExitCode, Object, [T.Text])
stoppedDeploy lost otherwise_ =
    withSystemTempDirectory "vault-stop" $ \directory -> do
        writeTimeSource directory devnet500
        made <- newIORef []
        accepted <- newIORef []
        submissions <- newIORef (0 :: Int)
        reads_ <- newIORef (0 :: Int)
        (_, recorded) <- recordedProvider made 100
        vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
        let dropped = dropping lost submissions accepted made recorded
            serving seen state
                | seenPath seen == "/tx_cbor" = do
                    number <- atomicModifyIORef' reads_ (\n -> (n + 1, n + 1))
                    fromMaybe dropped (otherwise_ number) seen state
                | otherwise = dropped seen state
        withFakeService serving $ \url seen -> do
            (code, out, _) <-
                withVariable "XDG_STATE_HOME" (Just (directory </> "state")) $
                    descriptorHolding rightPassphrase >>= \fd -> deployThrough url directory (SignerVault vault (Just fd) Nothing Nothing)
            asked <- map seenPath <$> seen
            case decodeStrict' (TE.encodeUtf8 (T.pack out)) of
                Just (Object receipt) -> pure (code, receipt, asked)
                _ -> fail ("no receipt: " <> out)

-- | What is left after a deploy whose first submission the provider dropped.
data Dropped = Dropped
    { droppedDirectory :: FilePath
    , droppedBundle :: FilePath
    , droppedValues :: [(String, String)]
    -- ^ the page's placeholders and this run's values
    , identitiesOf :: [T.Text]
    -- ^ the transactions of the saved bundle, in its order
    , droppedAccepted :: IORef [(T.Text, Value)]
    -- ^ what the provider took, newest first
    }

{- | A deploy signed from a vault against a provider that drops the submissions of these numbers, checked to have left the bundle its receipt names, not one
witness file and at least two transactions, and then the continuation.
-}
afterADroppedRun :: [Int] -> (Dropped -> IO ()) -> IO ()
afterADroppedRun lost continue =
    withSystemTempDirectory "vault-recovery" $ \directory -> do
        writeTimeSource directory devnet500
        made <- newIORef []
        accepted <- newIORef []
        submissions <- newIORef (0 :: Int)
        (_, recorded) <- recordedProvider made 100
        vault <- sealed rightPassphrase keyA >>= vaultFileIn directory
        let provider = dropping lost submissions accepted made recorded
        withFakeService provider $ \url _ -> do
            (code, out, _) <-
                withVariable "XDG_STATE_HOME" (Just (directory </> "state")) $
                    descriptorHolding rightPassphrase >>= \fd -> deployThrough url directory (SignerVault vault (Just fd) Nothing Nothing)
            code `shouldNotBe` ExitSuccess
            -- what the run leaves: the bundle, and not one witness
            saved <- savedBundle out
            written <- listDirectory (takeDirectory saved)
            filter (".witness" `isSuffixOf`) written `shouldBe` []
            bundle <- either (fail . renderBundleRefusal) pure . decodeBundle =<< BS.readFile saved
            let identities = [hexOf (bundleTxIdentity entry) | entry <- toList (bundleTransactions bundle)]
            length identities `shouldSatisfy` (> 1)
            continue
                Dropped
                    { droppedDirectory = directory
                    , droppedBundle = saved
                    , droppedValues = [("<BUNDLE_FILE>", saved), ("<SIGNER_VAULT>", vault), ("<PROVIDER_URL>", T.unpack url), ("<MAGIC>", "42")]
                    , identitiesOf = identities
                    , droppedAccepted = accepted
                    }
  where
    hexOf bytes = TE.decodeUtf8 (convertToBase Base16 (bytes :: ByteString))

-- | Where the run's receipt says it saved the bundle.
savedBundle :: String -> IO FilePath
savedBundle out = case decodeStrict' (TE.encodeUtf8 (T.pack out)) of
    Just (Object receipt)
        | Just (Object bundle) <- KeyMap.lookup "bundle" receipt
        , Just (String saved) <- KeyMap.lookup "saved" bundle ->
            pure (T.unpack saved)
    _ -> fail ("the receipt of the dropped run names no saved bundle: " <> out)

{- | The command lines of the block under the page's heading for a write signed in the run from a vault, each as the arguments of @ckeri@ with the placeholders
replaced. A line of the block that is not a @ckeri@ command, or keeps a placeholder, fails.
-}
pageCommands :: [(String, String)] -> IO [[String]]
pageCommands values = do
    path <- fromMaybe "../skills/ckeri/references/koios-recovery.md" <$> lookupEnv "KERI_RECOVERY_PAGE"
    page <- lines . T.unpack . TE.decodeUtf8 <$> BS.readFile path
    let section = drop 1 (dropWhile (/= heading) page)
        within = takeWhile (not . ("## " `isPrefixOf`)) section
        block = takeWhile (/= "```") (drop 1 (dropWhile (/= "```sh") within))
    mapM command (filter (not . null . words) block)
  where
    heading = "## A write signed in the run from a vault"
    command line = case words line of
        "ckeri" : arguments -> mapM filled arguments
        _ -> fail ("a line of the recovery page's block is not a ckeri command: " <> line)
    filled argument = case lookup argument values of
        Just value -> pure value
        Nothing
            | "<" `isPrefixOf` argument -> fail ("the recovery page has a placeholder this run has no value for: " <> argument)
            | otherwise -> pure argument

{- | The provider of the run and of the recovery. The submissions whose numbers are given are dropped with the answer of a service that could not reach its
node; every other one is taken and its transaction is then on the chain. The rest is the recorded provider's.
-}
dropping :: [Int] -> IORef Int -> IORef [(T.Text, Value)] -> IORef [(T.Text, Value)] -> Scene -> Scene
dropping lost submissions accepted made recorded seen state = case seenPath seen of
    "/submittx" -> do
        number <- atomicModifyIORef' submissions (\n -> (n + 1, n + 1))
        if number `elem` lost
            then respond 503 [] "the submit service could not reach its node"
            else do
                (hash, row) <- onChain (seenBody seen)
                modifyIORef' accepted ((hash, row) :)
                json (String hash)
    "/genesis" -> json (Array (pure (object ["networkmagic" .= (42 :: Int)])))
    "/tx_status" -> do
        taken <- readIORef accepted
        let rows =
                [ object ["tx_hash" .= hash, "num_confirmations" .= maybe Null (const (Number 1)) (lookup hash taken)]
                | hash <- asked "_tx_hashes"
                ]
        listing rows
    "/tx_cbor" -> do
        known <- (<>) <$> readIORef made <*> readIORef accepted
        json (Array (foldMap (\hash -> maybe mempty pure (lookup hash known)) (asked "_tx_hashes")))
    "/utxo_info" -> do
        known <- (<>) <$> readIORef made <*> readIORef accepted
        -- every output of a transaction the chain holds, the wallet's own funding and what the run's transactions made, reads as unspent
        listing
            [ object ["tx_hash" .= hash, "tx_index" .= (read (T.unpack (T.drop 1 position)) :: Int), "is_spent" .= False]
            | reference <- asked "_utxo_refs"
            , let (hash, position) = T.breakOn "#" reference
            , Just _ <- [lookup hash known]
            ]
    _ -> recorded seen state
  where
    json value = respond 200 [("content-type", "application/json")] (BL.toStrict (encode (value :: Value)))
    listing rows = respond 200 [("content-type", "application/json"), ("content-range", T.pack ("0-" <> show (length rows - 1) <> "/" <> show (length rows)))] (BL.toStrict (encode (rows :: [Value])))
    asked :: Key -> [T.Text]
    asked key = case decodeStrict' (seenBody seen) of
        Just (Object body) | Just (Array texts) <- KeyMap.lookup key body -> [text | String text <- toList texts]
        _ -> []

-- | A submitted transaction as the chain then holds it: its identifier and the row that gives its bytes.
onChain :: ByteString -> IO (T.Text, Value)
onChain bytes = do
    transaction <-
        either
            (fail . show)
            pure
            (decodeFullAnnotator (eraProtVerHigh @ConwayEra) "submitted transaction" decCBOR (BL.fromStrict bytes) :: Either DecoderError ConwayTx)
    let hash = renderTransactionId (transactionId transaction)
    pure
        ( hash
        , object
            [ "tx_hash" .= hash
            , "block_hash" .= T.replicate 32 "cd"
            , "absolute_slot" .= (100_100 :: Int)
            , "cbor" .= TE.decodeUtf8 (convertToBase Base16 bytes)
            ]
        )
