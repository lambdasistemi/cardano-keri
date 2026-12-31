{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAttestationCommandSpec
Description : the four commands run whole over a chain that keeps its outputs: what they print and what they never claim (#731)

The commands of the freshness attestation are run as the packaged ones are, over the chain of "Cardano.KERI.Deployment.RegistryBookingChain" and in a directory
of their own: the receipt each prints, the exit class of each refusal, the files each leaves and the sentence about what was spent. The routes of signing are the
two that differ for a message: a key file, whose transactions are signed, sent and confirmed in the run, and an external signer, whose run only stages them.
What a message says of a transaction is what the command observed: a transaction it built and left for the signer is not said to have been sent, and a record it
could not write is not said to be written.
-}
module Cardano.KERI.Deployment.RegistryAttestationCommandSpec (spec, openerOver, publishSettings) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.AID.Freshness (attestationName)
import Cardano.KERI.AID.Freshness.Reply (Carried (..))
import Cardano.KERI.Deployment.AttestationReplies (State (..), replyStream, stateOfInception)
import Cardano.KERI.Deployment.KelFixtures (Made (..))
import Cardano.KERI.Deployment.Registry.Attestation (AttestationFailure (..), AttestationRefusal (..))
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryWriter, hex)
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..), readAttestationPolicyRecord, writeAttestationPolicyRecord)
import Cardano.KERI.Deployment.Registry.SessionReads (SessionFailure (..))
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (Registered (..), factsOf, inceptionSpec, registered, repliesFrom, tipStartMs)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (Scripted, namesNothingOfTheProgram, receiptField, saysOnce, scriptedWriter, testKeyFile, testProvider)
import Cardano.KERI.Deployment.RegistryTokenFixture (worldResolver, worldToken)
import Cardano.KERI.TestSupport.Capture (runCaptured)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (throwIO)
import Control.Monad (forM, forM_)
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (isInfixOf)
import Data.Maybe (fromJust, fromMaybe)
import Data.Text qualified as T
import Data.Text.Encoding qualified as T
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.CLI.Trace (noTraceRequest)
import Singular.Registry.LedgerProvider (ReadFailure (..), WithheldText (..))
import System.Directory (createDirectory, listDirectory, withCurrentDirectory)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

zeroLine :: String
zeroLine = "nothing was submitted; nothing was spent"

-- | The opener over a world: the runtime a command is handed, valid until a slot well past the tip, with the payer the command is given.
openerOver :: World -> Addr -> IO Scripted
openerOver world payer = pure $ \_ use -> use ((runtimeOf noFaults world){rtValidityEnd = pure (EndAt (SlotNo 10_200))}, payer)

-- | Run a command in a directory of its own, over a writer, and say what it printed and left.
inScratch :: (FilePath -> IO a) -> IO a
inScratch action = withSystemTempDirectory "attestation-command" $ \scratch -> do
    let work = scratch </> "work"
    createDirectory work
    action work

publishSettings :: World -> Signer -> FilePath -> IO AttestationPublishSettings
publishSettings world signer out = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    pure
        AttestationPublishSettings
            { apBlueprint = blueprint
            , apProvider = testProvider 42
            , apSigner = signer
            , apConfirmTimeout = Nothing
            , apTrace = noTraceRequest
            , apRegistry = worldToken world
            , apReferenceOut = out
            }

-- | The writer of a run whose record path is taken by someone else after the command checked it and before it writes: the file the signer's tool or a second command leaves.
occupying :: FilePath -> RegistryWriter -> RegistryWriter
occupying path inner tracer command opened provider timeout token body = writeFile path "someone else's file" >> inner tracer command opened provider timeout token body

spec :: Spec
spec = describe "#731 ckeri attestation, run whole" $ around_ withinOneMinute $ do
    publishSpec
    mintSpec
    burnSpec
    unreadSpec
    renderSpec

publishSpec :: Spec
publishSpec = describe "publish" $ do
    it "signed in the run: the receipt names the policy, the output and its size, the record file is written once and the chain holds the output the record names" $ do
        world <- newAttestedWorld 1_000
        inScratch $ \work -> do
            settings <- publishSettings world (SignerKeyFile testKeyFile) (work </> "attestation-reference.json")
            opener <- openerOver world walletAddress
            (code, out, err) <- withCurrentDirectory work (runCaptured (runAttestationPublishWith (worldResolver world) (scriptedWriter opener) settings))
            code `shouldBe` ExitSuccess
            err `shouldSatisfy` ("ckeri: not for mainnet" `isInfixOf`)
            recorded <- readAttestationPolicyRecord (work </> "attestation-reference.json") >>= either (fail . show) pure
            receiptField "policy-id" out `shouldBe` Just (hex (attestationPolicy recorded))
            let OutputReference tx ix = attestationReference recorded
            receiptField "reference-output" out `shouldBe` Just (hex tx <> "#" <> show ix)
            receiptField "reference-script-bytes" out `shouldBe` Just (show (attestationProgramBytes recorded))
            listDirectory work >>= (`shouldBe` ["attestation-reference.json"])
            -- a second run refuses the occupied path before it builds anything
            sent <- submissionsMade world
            (again, againOut, _) <- withCurrentDirectory work (runCaptured (runAttestationPublishWith (worldResolver world) (scriptedWriter opener) settings))
            again `shouldBe` exitCodeOf ClientRefusal
            fmap ("file-exists" `isInfixOf`) (receiptField "reason" againOut) `shouldBe` Just True
            receiptField "spend" againOut `shouldBe` Just zeroLine
            submissionsMade world `shouldReturn` sent
    it "staged for an external signer, with the record path taken before it writes: the failure is the file's and says what was not done, and claims nothing of a transaction it did not observe" $ do
        world <- newAttestedWorld 1_000
        inScratch $ \work -> do
            let path = work </> "attestation-reference.json"
            settings <- publishSettings world (SignerExternal "addr_test1vzyg8ndhzscnk7krsfrvrhvddlplsp8320qlr3x28ptphgqlxnx9d" (work </> "publish.bundle")) path
            opener <- openerOver world walletAddress
            (code, out, _) <- withCurrentDirectory work (runCaptured (runAttestationPublishWith (worldResolver world) (occupying path (scriptedWriter opener)) settings))
            code `shouldBe` exitCodeOf ClientRefusal
            let reason = fromMaybe "" (receiptField "reason" out)
            reason `shouldSatisfy` ("file-exists" `isInfixOf`)
            reason `shouldSatisfy` ("the record was not written" `isInfixOf`)
            -- what the command observed on this route: the transaction was built and left for the signer, none was signed or sent
            reason `shouldSatisfy` ("left for the signer" `isInfixOf`)
            -- and nothing it did not observe
            forM_ ["handed over", "settled", "carries the policy", "was sent", "confirmed"] $ \claim ->
                (claim, claim `isInfixOf` out) `shouldBe` (claim, False)
            readFile path `shouldReturn` "someone else's file"
    it "signed in the run, with the record path taken before it writes: the transaction did settle, and says so, and the record was not written" $ do
        world <- newAttestedWorld 1_000
        inScratch $ \work -> do
            let path = work </> "attestation-reference.json"
            settings <- publishSettings world (SignerKeyFile testKeyFile) path
            opener <- openerOver world walletAddress
            (code, out, _) <- withCurrentDirectory work (runCaptured (runAttestationPublishWith (worldResolver world) (occupying path (scriptedWriter opener)) settings))
            code `shouldBe` exitCodeOf ClientRefusal
            let reason = fromMaybe "" (receiptField "reason" out)
            reason `shouldSatisfy` ("file-exists" `isInfixOf`)
            reason `shouldSatisfy` ("the record was not written" `isInfixOf`)
            reason `shouldSatisfy` ("the publication settled" `isInfixOf`)
            readFile path `shouldReturn` "someone else's file"

-- | The record of the publication the world holds, as a file the command is told to read, and the settings of a mint over it.
mintSettings :: Registered -> Signer -> FilePath -> FilePath -> IO AttestationMintSettings
mintSettings r signer record replies = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    pure
        AttestationMintSettings
            { amBlueprint = blueprint
            , amProvider = testProvider 42
            , amSigner = signer
            , amConfirmTimeout = Nothing
            , amTrace = noTraceRequest
            , amRegistry = worldToken (rgWorld r)
            , amAid = T.decodeUtf8 (madeAid (rgMade r))
            , amReplies = replies
            , amReference = record
            }

mintSpec :: Spec
mintSpec = describe "mint" $ do
    it "signed in the run: the receipt names the token of the facts the replies state, the replies and the output that holds it, and the chain holds the token" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
                from = tipStartMs (rgWorld r) - 30_000
            written <- writeAttestationPolicyRecord record (rgRecord r)
            either (fail . show) pure written
            BS.writeFile (work </> "replies.cesr") (repliesFrom (rgMade r) from)
            settings <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "replies.cesr")
            opener <- openerOver (rgWorld r) walletAddress
            (code, out, _) <- withCurrentDirectory work (runCaptured (runAttestationMintWith (worldResolver (rgWorld r)) (scriptedWriter opener) settings))
            code `shouldBe` ExitSuccess
            receiptField "attestation-name" out `shouldBe` Just (hex (attestationName (factsOf r from 12)))
            receiptField "attestation-replies" out `shouldBe` Just "12"
            receiptField "attested-at" out `shouldBe` Just (show from)
    it "names, for the empty file, a witness twice, a witness the checkpoint does not list and replies that disagree, the model's refusal and not the implementation's constructor" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
                from = tipStartMs (rgWorld r) - 30_000
                state = stateOfInception inceptionSpec (rgMade r)
                reply seed facts = replyStream facts seed from (from - 3_600_000)
                other = state{stCarried = (stCarried state){cdS = "1"}}
                cases =
                    [ ("noReplies", BS.empty)
                    , ("duplicateWitness", reply 20 state <> reply 20 state)
                    , ("unlistedWitness", reply 20 state <> reply 99 state)
                    , ("disagreeingReplies", reply 20 state <> reply 21 other)
                    ]
            written <- writeAttestationPolicyRecord record (rgRecord r)
            either (fail . show) pure written
            opener <- openerOver (rgWorld r) walletAddress
            sent <- submissionsMade (rgWorld r)
            forM_ cases $ \(named, stream) -> do
                BS.writeFile (work </> "replies.cesr") stream
                settings <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "replies.cesr")
                (code, out, _) <- withCurrentDirectory work (runCaptured (runAttestationMintWith (worldResolver (rgWorld r)) (scriptedWriter opener) settings))
                code `shouldBe` exitCodeOf ClientRefusal
                let reason = fromMaybe "" (receiptField "reason" out)
                (named, (named <> ":") `isInfixOf` reason) `shouldBe` (named, True)
                forM_ ["NoRepliesToAssemble", "SameWitnessTwice", "WitnessNotListed", "RepliesDisagree", "RepliesRefused", "AssembleError"] $ \constructor ->
                    (constructor, constructor `isInfixOf` reason) `shouldBe` (constructor, False)
                (named, zeroLine `isInfixOf` reason) `shouldBe` (named, True)
            submissionsMade (rgWorld r) `shouldReturn` sent
    it "says in words what is wrong with an attestation reference record it cannot read, with no name of the program, and builds nothing" $ do
        r <- registered
        inScratch $ \work -> do
            let good = work </> "attestation-reference.json"
                -- a file name may hold a line break: each reason names it on one line
                broken = work </> "broken\nrecord.json"
            writeAttestationPolicyRecord good (rgRecord r) >>= either (fail . show) pure
            written <- Aeson.eitherDecodeFileStrict good >>= either fail pure :: IO Aeson.Object
            let document key value = BSL.toStrict (Aeson.encode (KeyMap.insert key value written))
                reference key value = case KeyMap.lookup "reference" written of
                    Just (Aeson.Object held) -> document "reference" (Aeson.Object (KeyMap.insert key value held))
                    _ -> error "the record has no reference"
            BS.writeFile (work </> "replies.cesr") (repliesFrom (rgMade r) (tipStartMs (rgWorld r) - 30_000))
            opener <- openerOver (rgWorld r) walletAddress
            sent <- submissionsMade (rgWorld r)
            answers <-
                forM
                    [ ("not a record", "it is not JSON")
                    , ("[]", "the document is not a JSON object")
                    , ("{}", "there is no value at schema_version")
                    , (document "schema_version" (Aeson.String "one"), "the value at schema_version is not of the kind this field takes")
                    , (document "schema_version" (Aeson.Number 99), "its schema version is 99, which this version does not read")
                    , (document "network" (Aeson.Number 7), "the network is 7, which is neither 0 nor 1")
                    , (document "policy" (Aeson.String "zz"), "the value at policy is not hexadecimal")
                    , (document "policy" (Aeson.String "ab"), "the value at policy is 1 byte where 28 are needed")
                    , (reference "index" (Aeson.Number (-1)), "the output index at reference.index is below zero")
                    ]
                    $ \(text, said) -> do
                        BS.writeFile broken text
                        settings <- mintSettings r (SignerKeyFile testKeyFile) broken (work </> "replies.cesr")
                        (code, out, _) <- withCurrentDirectory work (runCaptured (runAttestationMintWith (worldResolver (rgWorld r)) (scriptedWriter opener) settings))
                        let reason = fromMaybe "" (receiptField "reason" out)
                        pure (("attestation-reference-invalid: " <> work </> "broken\\nrecord.json" <> ": " <> said, code), reason)
            -- every record is asked before any is judged, so one run shows each that is wrong
            [answer | answer@((said, code), reason) <- answers, code /= exitCodeOf ClientRefusal || not (said `isInfixOf` reason)] `shouldBe` []
            namesNothingOfTheProgram (concatMap (map ("reason: " <>) . lines . snd) answers)
            submissionsMade (rgWorld r) `shouldReturn` sent
    it "refuses replies of a state other than the checkpoint's with the model's name, a missing replies file and a missing record, each before anything is sent" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
            written <- writeAttestationPolicyRecord record (rgRecord r)
            either (fail . show) pure written
            -- the replies are of a witness set that does not list the signers: nothing here is a stream of replies at all
            BS.writeFile (work </> "garbled.cesr") "not replies"
            opener <- openerOver (rgWorld r) walletAddress
            sent <- submissionsMade (rgWorld r)
            let run settings = withCurrentDirectory work (runCaptured (runAttestationMintWith (worldResolver (rgWorld r)) (scriptedWriter opener) settings))
            garbled <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "garbled.cesr")
            (code, out, _) <- run garbled
            code `shouldBe` exitCodeOf ClientRefusal
            fmap ("malformed:" `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
            fmap (zeroLine `isInfixOf`) (receiptField "reason" out) `shouldBe` Just True
            missing <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "absent.cesr")
            (code2, out2, _) <- run missing
            code2 `shouldBe` exitCodeOf ClientRefusal
            fmap ("replies-unreadable" `isInfixOf`) (receiptField "reason" out2) `shouldBe` Just True
            noRecord <- mintSettings r (SignerKeyFile testKeyFile) (work </> "absent.json") (work </> "garbled.cesr")
            (code3, out3, _) <- run noRecord
            code3 `shouldBe` exitCodeOf ClientRefusal
            fmap ("file-error" `isInfixOf`) (receiptField "reason" out3) `shouldBe` Just True
            submissionsMade (rgWorld r) `shouldReturn` sent

burnSpec :: Spec
burnSpec = describe "burn" $ do
    it "burns the attestation the wallet holds, and refuses a name the wallet does not hold and a name that is not 64 hexadecimal digits, by name and with nothing spent" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
                from = tipStartMs (rgWorld r) - 30_000
                name = attestationName (factsOf r from 12)
            written <- writeAttestationPolicyRecord record (rgRecord r)
            either (fail . show) pure written
            BS.writeFile (work </> "replies.cesr") (repliesFrom (rgMade r) from)
            minting <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "replies.cesr")
            opener <- openerOver (rgWorld r) walletAddress
            _ <- withCurrentDirectory work (runCaptured (runAttestationMintWith (worldResolver (rgWorld r)) (scriptedWriter opener) minting))
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            let burning spelled =
                    AttestationBurnSettings
                        { abBlueprint = blueprint
                        , abProvider = testProvider 42
                        , abSigner = SignerKeyFile testKeyFile
                        , abConfirmTimeout = Nothing
                        , abTrace = noTraceRequest
                        , abRegistry = worldToken (rgWorld r)
                        , abTokenName = T.pack spelled
                        , abReference = record
                        }
                run settings = withCurrentDirectory work (runCaptured (runAttestationBurnWith (worldResolver (rgWorld r)) (scriptedWriter opener) settings))
            sentBefore <- submissionsMade (rgWorld r)
            (other, otherOut, _) <- run (burning (hex (BS.replicate 32 0x99)))
            other `shouldBe` exitCodeOf ClientRefusal
            fmap ("nothing-held" `isInfixOf`) (receiptField "reason" otherOut) `shouldBe` Just True
            fmap (zeroLine `isInfixOf`) (receiptField "reason" otherOut) `shouldBe` Just True
            (bad, badOut, _) <- run (burning "not-hexadecimal")
            bad `shouldBe` exitCodeOf ClientRefusal
            fmap ("token-name-invalid" `isInfixOf`) (receiptField "reason" badOut) `shouldBe` Just True
            -- a character outside ASCII is not a hexadecimal digit, though its low byte is one
            (wide, wideOut, _) <- run (burning (replicate 63 '0' <> "\353"))
            wide `shouldBe` exitCodeOf ClientRefusal
            fmap ("token-name-invalid" `isInfixOf`) (receiptField "reason" wideOut) `shouldBe` Just True
            submissionsMade (rgWorld r) `shouldReturn` sentBefore
            (code, out, _) <- run (burning (hex name))
            code `shouldBe` ExitSuccess
            receiptField "attestation-name" out `shouldBe` Just (hex name)

{- | A write of the attestation commands whose first read of the chain is given as unavailable: it ends as node-unavailable with nothing sent, and says
what the provider may have done, once.
-}
unreadSpec :: Spec
unreadSpec = describe "a first read the provider gives as unavailable" $ do
    it "publish says it did not answer, failed or refused, once" $ do
        world <- newAttestedWorld 1_000
        inScratch $ \work -> do
            settings <- publishSettings world (SignerKeyFile testKeyFile) (work </> "attestation-reference.json")
            opener <- openerOver world walletAddress
            endsUnread work world (\writer -> runAttestationPublishWith (worldResolver world) writer settings) opener
    it "mint says it did not answer, failed or refused, once" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
            writeAttestationPolicyRecord record (rgRecord r) >>= either (fail . show) pure
            BS.writeFile (work </> "replies.cesr") (repliesFrom (rgMade r) (tipStartMs (rgWorld r) - 30_000))
            settings <- mintSettings r (SignerKeyFile testKeyFile) record (work </> "replies.cesr")
            opener <- openerOver (rgWorld r) walletAddress
            endsUnread work (rgWorld r) (\writer -> runAttestationMintWith (worldResolver (rgWorld r)) writer settings) opener
    it "burn says it did not answer, failed or refused, once" $ do
        r <- registered
        inScratch $ \work -> do
            let record = work </> "attestation-reference.json"
            writeAttestationPolicyRecord record (rgRecord r) >>= either (fail . show) pure
            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
            opener <- openerOver (rgWorld r) walletAddress
            let settings =
                    AttestationBurnSettings
                        { abBlueprint = blueprint
                        , abProvider = testProvider 42
                        , abSigner = SignerKeyFile testKeyFile
                        , abConfirmTimeout = Nothing
                        , abTrace = noTraceRequest
                        , abRegistry = worldToken (rgWorld r)
                        , abTokenName = T.pack (hex (BS.replicate 32 0x99))
                        , abReference = record
                        }
            endsUnread work (rgWorld r) (\writer -> runAttestationBurnWith (worldResolver (rgWorld r)) writer settings) opener
  where
    endsUnread work world command opener = do
        fired <- newIORef False
        let refuse :: IO a
            refuse = writeIORef fired True >> throwIO (ProviderReadFailed (ProviderUnavailable (WithheldText "too many requests, token ab12cd")))
            unread runtime = runtime{rtUtxosAt = const refuse, rtOutputs = const refuse, rtObserve = refuse}
        sent <- submissionsMade world
        (code, out, err) <- withCurrentDirectory work (runCaptured (command (scriptedWriter (\reached use -> opener reached (\(runtime, payer) -> use (unread runtime, payer))))))
        readIORef fired `shouldReturn` True
        submissionsMade world `shouldReturn` sent
        code `shouldBe` exitCodeOf NodeUnavailable
        let said = fromMaybe "" (receiptField "reason" out) <> "\n" <> fromMaybe "" (receiptField "spend" out)
        saysOnce said (out <> err)
        said `shouldSatisfy` isInfixOf zeroLine
        (out <> err) `shouldSatisfy` (not . isInfixOf "ab12cd")

renderSpec :: Spec
renderSpec = describe "what a stopped command says" $
    it "says that nothing was sent only of a refusal made before a transaction exists, and of a transaction it built says only that it did" $ do
        let built = TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x5a))))
            said refusal = unlines (renderAttestationFailure "attestation publish" "publish" (AttestationRefused refusal))
        said NoValidityWindow `shouldSatisfy` isInfixOf zeroLine
        said (NothingHeld (BS.replicate 32 0x99)) `shouldSatisfy` isInfixOf zeroLine
        said (NoReferenceOutput built) `shouldSatisfy` (not . isInfixOf zeroLine)
        said (NoReferenceOutput built) `shouldSatisfy` isInfixOf (hex (BS.replicate 32 0x5a))
        said (NoReferenceOutput built) `shouldSatisfy` (not . isInfixOf "before any transaction")
