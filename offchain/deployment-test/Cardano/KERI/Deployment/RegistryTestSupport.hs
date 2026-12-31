{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryTestSupport
Description : What the specs of the five registry commands share (#621)

The five commands run over a ledger provider and take Singular's typed signer. Their specs drive them over scripted chains: an opener that
hands the command a runtime over a simulated chain instead of reaching a provider. This module gives them the three things they
need in common: provider settings, a signing-key file the command can really load (the signer is opened before the opener is
reached), and the scripted node-style opener presented as the writer the command takes.
-}
module Cardano.KERI.Deployment.RegistryTestSupport (
    addressOf,
    testProvider,
    testKeyFile,
    testPayer,
    seedName,
    registryScriptsOf,
    seedInputOf,
    Reached (..),
    Scripted,
    Provided (..),
    providerOver,
    unreadableProvider,
    noSessionProvider,
    scriptedWriter,
    scriptedFoldWriter,
    scriptedDeployWriter,
    settleByScript,
    receiptField,
    withheldSentence,
    saysOnce,
    receiptList,
    quotationMark,
    librarySaid,
    quoted,
    namesNothingOfTheProgram,
) where

import Cardano.Crypto.DSIGN (Ed25519DSIGN, SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Class (rawDeserialiseSignKeyDSIGN, rawSerialiseSignKeyDSIGN)
import Cardano.KERI.AID.Application (OutputReference)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts, RegistryTerms, deriveAttestedRegistryScripts, seedInput, stateTokenName)
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..))
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter)
import Cardano.KERI.Deployment.Registry.KeySource (OpenedSigner (..))
import Cardano.KERI.Deployment.Registry.Write (DeployRun (..), DeployWriter)
import Cardano.KERI.Deployment.Script (Blueprint)
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..), renderTransactionId, transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Submitter qualified as Submitter
import Control.Exception (SomeAsyncException, SomeException, fromException, throwIO, try)
import Data.Aeson (Value (..), decode, encode, object, (.=))
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Char (isLower, isUpper)
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isPrefixOf, tails)
import Data.Maybe (fromJust, fromMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8With, encodeUtf8)
import Data.Text.Encoding.Error (lenientDecode)
import Singular.CLI.Failure (failWith)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (AcquireFailure, Asset, LedgerProvider (..), Session)
import Singular.Registry.ProviderAddress (ProviderAddress, providerAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.WaitTypes (WaitFailure)
import Singular.Registry.Wallet (Wallet (..), bech32Address, walletFromSignKey)
import System.Directory (getTemporaryDirectory)
import System.FilePath ((</>))
import System.IO.Unsafe (unsafePerformIO)
import Test.Hspec (Expectation, shouldBe)

-- | The name of the state token of the registry a seed and an application create, for a seed a test knows to be an output.
seedName :: OutputReference -> ByteString -> ByteString
seedName seed application = either (error . ("the seed of a test registry: " <>)) id (stateTokenName seed application)

-- | The ledger input a test registry's seed names.
seedInputOf :: OutputReference -> TxIn
seedInputOf seed = either (error . ("the seed of a test registry: " <>)) id (seedInput seed)

-- | The provider address of a text a test knows to be one.
addressOf :: String -> ProviderAddress
addressOf given = fromMaybe (error ("not a provider address: " <> given)) (providerAddress given)

-- | Provider settings of a network magic: a URL no command connects to in these specs.
testProvider :: Int -> ProviderSettings
testProvider magic =
    ProviderSettings
        { providerUrl = addressOf "http://koios.invalid"
        , providerMagic = fromIntegral magic
        , providerTokenFile = Nothing
        , providerTimeDirectory = Nothing
        }

-- | The key of the spec payer: a key no other example uses as a wrong one.
payerKey :: SignKeyDSIGN Ed25519DSIGN
payerKey = fromJust (rawDeserialiseSignKeyDSIGN (BS.replicate 32 0x77))

-- | The payer's key in the shape of a key file.
envelope :: Value
envelope = envelopeOfKey payerKey

-- | A key in the shape of a key file.
envelopeOfKey :: SignKeyDSIGN Ed25519DSIGN -> Value
envelopeOfKey key =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("5820" <> B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN key)))
        ]

{- | A payment signing-key file the command can load, written once for the run of the suite: a key of its own that no
other example uses as a wrong key.
-}
testKeyFile :: FilePath
testKeyFile = unsafePerformIO $ do
    directory <- getTemporaryDirectory
    let path = directory </> "ckeri-registry-spec-payment.skey"
    BL.writeFile path (encode envelope)
    pure path
{-# NOINLINE testKeyFile #-}

-- | The address of the spec payer on the test magic 42: the payer a command derives from 'testKeyFile'.
testPayer :: Text
testPayer = T.pack (bech32Address (walletAddr (walletFromSignKey 42 payerKey)))

-- | What a scripted write was handed by the command: the command's name, the signer as it was opened, the provider, the payer's address, the confirmation time and the registry's token.
data Reached = Reached
    { reachedCommand :: Text
    , reachedSigner :: Signer
    , reachedProvider :: ProviderSettings
    , reachedPayer :: Text
    , reachedTimeout :: Maybe Int
    , reachedToken :: Asset
    }
    deriving stock (Eq, Show)

-- | What a scripted write hands a command: the runtime over a simulated chain and the ledger provider whose sessions the command acquires.
data Provided = Provided
    { providedRuntime :: RegistryRuntime
    , providedProvider :: LedgerProvider NoWitness IO
    }

-- | A provider whose every acquisition runs the session it is given.
providerOver :: Session NoWitness IO -> LedgerProvider NoWitness IO
providerOver session = LedgerProvider{acquire = \_ use -> Right <$> use session, submitTx = \_ _ -> fail "a transaction was submitted through a provider the spec gave a session"}

-- | A provider whose every acquisition is refused with the failure it is given.
unreadableProvider :: AcquireFailure -> LedgerProvider NoWitness IO
unreadableProvider failure = LedgerProvider{acquire = \_ _ -> pure (Left failure), submitTx = \_ _ -> fail "a transaction was submitted through an unreadable provider"}

-- | A provider the command must never acquire a session from.
noSessionProvider :: LedgerProvider NoWitness IO
noSessionProvider = LedgerProvider{acquire = \_ _ -> fail "a session was acquired", submitTx = \_ _ -> fail "a transaction was submitted"}

{- | How a spec hands a command a chain: what the write was handed, and the use the command makes of the runtime and the paying address it is given. The shape the specs
scripted their openers in, now taken by 'scriptedWriter' and not by a command.
-}
type Scripted = Reached -> ((RegistryRuntime, Addr) -> IO ()) -> IO ()

{- | The way a transaction leaves a scripted write: signed, handed over and observed through the transactions of the runtime the spec gives, as a write of the registry does through
Singular's submit core. A transaction the chain refuses is a ledger refusal, worded as that core words it (journalledSubmit: the step, "refused by the node", the reason). A transaction the node took whose observation then fails is named as accepted and left unresolved, never resubmitted, in the class that core gives it.
-}
settleByScript :: TransactionRuntime IO -> Text -> ConwayTx -> IO ConwayTx
settleByScript transactions name tx = do
    signed <- trSign transactions tx >>= either (failWith ClientRefusal . ("signing-refused: " <>) . show) pure
    submitted <- trSubmit transactions signed
    case submitted of
        Submitter.Rejected reason -> failWith LedgerRefusal (T.unpack name <> " refused by the node: " <> show (decodeUtf8With lenientDecode reason))
        Submitter.Submitted _ ->
            try @SomeException (trObserve transactions (transactionId signed)) >>= \case
                Right () -> pure signed
                Left failure
                    | Just (cancellation :: SomeAsyncException) <- fromException failure -> throwIO cancellation
                    -- a wait that gave up keeps its own type for the caller to recognise, as Singular's submit core lets it out
                    | Just (_ :: WaitFailure) <- fromException failure -> throwIO failure
                    | otherwise ->
                        -- as Singular's submit core words an accepted transaction whose confirmation wait failed: named, journalled unresolved, never resubmitted
                        failWith Partial (T.unpack (renderTransactionId (transactionId signed)) <> " was accepted by the node, but waiting for its confirmation failed (" <> show failure <> "); it is journalled unresolved and never resubmitted")

{- | Singular's write as a test gives it to a command: the body runs over the runtime the script gives, whose transactions leave through 'settleByScript', and the receipt is made, printed
and exited with by Singular's own @finish@, from the failure or the fields the body gives, as the packaged write does. A script that does not run the use leaves the command at once, as a
write whose provider could not be opened does not reach the body.
-}
scriptedWriter :: Scripted -> RegistryWriter
scriptedWriter script = scriptedFoldWriter (\reached use -> script reached (\(runtime, payer) -> use (Provided runtime noSessionProvider) payer))

-- | The same for a command that reads the chain as a session too: the script gives the whole 'Provided'.
scriptedFoldWriter :: (Reached -> (Provided -> Addr -> IO ()) -> IO ()) -> RegistryWriter
scriptedFoldWriter script _tracer command opened provider confirmTimeout token body = do
    answered <- newIORef Nothing
    script (Reached command (openedSigner opened) provider (openedPayer opened) confirmTimeout token) $ \provided payer -> do
        let settling = (providedRuntime provided){rtSettle = settleByScript (rtTransactions (providedRuntime provided))}
            -- a run signed by an external signer stages its transactions and sends none
            staged = case openedSigner opened of
                SignerExternal{} -> True
                _ -> False
        fields <- body staged (providedProvider provided) settling payer
        writeIORef answered (Just (receipt command Success fields))
    -- a script that does not run the use leaves the command at once, as a write whose provider could not be opened does not reach the body
    readIORef answered >>= maybe (pure (receipt command Success [])) pure

{- | The write of a deployment as a test gives it: the body runs over the runtime the script gives, unstaged, with nothing to reconcile. What the body answers is what the command prints. A
script that does not run the use ends the command with a refusal that says so.
-}
scriptedDeployWriter :: Scripted -> DeployWriter
scriptedDeployWriter script _tracer opened provider confirmTimeout token body = do
    answered <- newIORef Nothing
    script (Reached "registry deploy" (openedSigner opened) provider (openedPayer opened) confirmTimeout token) $ \(runtime, payer) -> do
        let settling = runtime{rtSettle = settleByScript (rtTransactions runtime)}
        body DeployRun{deployReconciled = Null, deployRuntime = settling, deployPayer = payer}
            >>= writeIORef answered . Just
    readIORef answered >>= maybe (failWith ClientRefusal "the script did not run the deployment") pure

-- | What a person reads where the provider gives a read as unavailable and keeps its reason to itself.
withheldSentence :: String
withheldSentence = "the provider did not answer, failed, or refused the request (a wrong or expired key, or a request limit), and ckeri is not told which: check the address, the key and the service; anything it said is <not published>"

-- | The sentence is in what was said exactly once, and nothing printed holds a name of the program.
saysOnce :: String -> String -> Expectation
saysOnce said printed = do
    length (filter (withheldSentence `isPrefixOf`) (tails said)) `shouldBe` 1
    filter (`isInfixOf` (said <> printed)) ["ProviderUnavailable", "ProviderReadFailed", "ProviderNotAcquired", "AcquisitionReadFailure", "HistoryReadFailure", "WithheldText"] `shouldBe` []

-- | How a text that the provider's library wrote is announced, up to the quotation mark that opens it.
quotationMark :: String
quotationMark = "the history reader said: \""

-- | A text of the provider's library as a line quotes it.
quoted :: String -> String
quoted text = quotationMark <> text <> "\""

-- | A text of the provider's library as a refusal outside the history quotes it.
librarySaid :: String -> String
librarySaid text = libraryMark <> text <> "\""

libraryMark :: String
libraryMark = "the provider's library said: \""

{- | No line that gives a cause holds a name of the program, such as a constructor's, in the words of @ckeri@: outside a quotation that is
announced, none holds a lower-case letter directly before a capital. What is quoted is the text of the provider's library.
A word with a slash in it is a file's path, which is the user's and not @ckeri@'s: a temporary folder's random letters would else decide the verdict.
-}
namesNothingOfTheProgram :: [String] -> Expectation
namesNothingOfTheProgram printed = filter joined (map (ours . T.pack) (filter givesACause printed)) `shouldBe` []
  where
    givesACause line = any (`isPrefixOf` line) ["reason: ", "checkpoint: ", "checkpoint-token: ", "fold-chain-point: ", "qualified-prefix: ", "ckeri: "]
    joined line = any camel (filter (notElem '/') (words line))
    camel word = or (zipWith (\a b -> isLower a && isUpper b) word (drop 1 word))
    -- the line without the quotation: what comes before its announcement and after the mark that closes it
    ours line = T.unpack (foldl' unquoted line [quotationMark, libraryMark])
    unquoted line mark = case T.breakOn (T.pack mark) line of
        (ahead, quotation)
            | T.null quotation -> ahead
            | otherwise -> ahead <> T.takeWhileEnd (/= '"') (T.drop (length mark) quotation)

{- | The text a receipt printed gives under a label at its top: what a command that ends in Singular's receipt says of one value it made, as the labelled lines of the retired
report said it.
-}
receiptField :: String -> String -> Maybe String
receiptField label printed = case decode (BL.fromStrict (encodeUtf8 (T.pack printed))) of
    Just (Object fields) | Just (String text) <- KeyMap.lookup (Key.fromString label) fields -> Just (T.unpack text)
    _ -> Nothing

-- | The texts a receipt printed gives under a label at its top, for a field that is a list of texts; none when any entry is not text.
receiptList :: String -> String -> Maybe [String]
receiptList label printed = case decode (BL.fromStrict (encodeUtf8 (T.pack printed))) of
    Just (Object fields) | Just (Array items) <- KeyMap.lookup (Key.fromString label) fields -> traverse textOf (toList items)
    _ -> Nothing
  where
    -- an entry that is not text refuses the whole list: a receipt with an extra null is not the receipt asked for
    textOf = \case
        String text -> Just (T.unpack text)
        _ -> Nothing

{- | The scripts of the registry the seed opens, from the terms and the blueprint: the registry of a deployment, without the two policies that
publish its change attestation.
-}
registryScriptsOf :: RegistryTerms -> OutputReference -> Blueprint -> Either String RegistryScripts
registryScriptsOf terms seed blueprint = attestedScripts <$> deriveAttestedRegistryScripts terms seed blueprint
