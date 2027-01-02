{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : E2E.Registry.InstalledDeploy
Description : The installed command creates the registry the library books into
-}
module E2E.Registry.InstalledDeploy (
    DeployTiming (..),
    stagedBareDevnet,
    stagedBareDevnetWithin,
    stagedBareDevnetStarted,
    stagedFacadeDevnetStarted,
    providerArgsFor,
    facadeProviderSettings,
    txInOfReference,
    signingKeyEnvelope,
    testAddressText,
    freshScratch,
    walletLovelace,
    attestedDeployJourney,
    registryDeployJourney,
    requestText,
) where

import Cardano.Crypto.DSIGN (SignKeyDSIGN, rawSerialiseSignKeyDSIGN)
import Cardano.Crypto.DSIGN.Ed25519 (Ed25519DSIGN)
import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (ApplicationParameters (..), OutputReference (..), RegistrationData (..), RegistryIdentity (..), configurationRecord)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), rotatedLive)
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..))
import Cardano.KERI.AID.Consumer qualified as Consumer
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.AID.E2E.DevnetTerms (checkpointJourneyTerms, checkpointValiditySlots, devnetTerms)
import Cardano.KERI.AID.E2E.EvaluationParity (evaluationsOf)
import Cardano.KERI.AID.E2E.RegistrationFold (registryProof)
import Cardano.KERI.AID.E2E.Script (ScriptArtifact (..), loadBlueprint)
import Cardano.KERI.AID.Release qualified as Rel
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (InceptionExport (..), RotationExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Advance (planAdvanceFor)
import Cardano.KERI.Deployment.Registry.Derivation (deriveDeployment, providerDerivationAccess, renderDerivationRefusal)
import Cardano.KERI.Deployment.Registry.Files qualified as Files
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Deploy qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..), configurationTokenName, scriptOfProgram)
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.Script (CheckpointTerms (..), RefutationRule (..))
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.Ledger.Address (Addr (..), serialiseAddr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, txIdTx)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL, mkBasicTxBody, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (addrTxOutL, coinTxOutL, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Network (Testnet), StrictMaybe (SJust, SNothing), TxIx (..))
import Cardano.Ledger.Binary (decCBOR, decodeFullAnnotator, serialize)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (bodyTxL, eraProtVerHigh)
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash, unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.E2E.Devnet (withCardanoNode)
import Cardano.Node.Client.E2E.Governance (enactPV11Transition)
import Cardano.Node.Client.E2E.Setup (addKeyWitness, assertPV11Enacted, devnetMagic, genesisAddr, genesisDir, genesisSignKey)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.N2C.Connection (
    newLSQChannel,
    newLTxSChannel,
    runNodeClient,
 )
import Cardano.Node.Client.N2C.Provider (mkN2CProvider)
import Cardano.Node.Client.N2C.Submitter (mkN2CSubmitter)
import Cardano.Node.Client.N2C.Types (LSQChannel, LTxSChannel)
import Cardano.Node.Client.Provider (
    LedgerSnapshot (..),
    Provider (..),
    SlotNo (..),
 )
import Codec.Binary.Bech32 qualified as Bech32
import Control.Applicative ((<|>))
import Control.Concurrent (threadDelay)
import Control.Concurrent.Async (async, cancel)
import Control.Exception (finally)
import Control.Monad (forM, forM_, unless, when)
import Data.Aeson (Value (..), eitherDecodeFileStrict, eitherDecodeStrict', toJSON)
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Bifunctor qualified as Bifunctor
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BSL
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft)
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.List (isInfixOf, isSuffixOf, nub, sort)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust)
import Data.Set qualified as Set
import Data.Text qualified as Text
import Data.Time.Clock.POSIX (getPOSIXTime, utcTimeToPOSIXSeconds)
import Data.Time.Format.ISO8601 (iso8601ParseM)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import Singular.Reader qualified as Reader
import Singular.Registry.ContractTable qualified as Table
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (Asset, LedgerProvider, OutputQuery (..), ReadFailure, Session (..))
import Singular.Registry.ProviderAddress (providerAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import Singular.Registry.TrieState qualified as Trie
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Preimage qualified as Preimage
import Singular.State.Records (stateDatum)
import System.Directory qualified as Dir
import System.Environment (getEnvironment, lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath (takeDirectory, (</>))
import System.IO (BufferMode (LineBuffering), hGetLine, hSetBuffering, stderr, stdout)
import System.Process qualified as Proc

-- | The devnet a deployment journey runs on: the hosted one, or one with preprod's timing.
data DeployTiming = HostedTiming | PreprodTiming
    deriving stock (Eq, Show)

{- | The terms the journey deploys with: the checkpoint journeys' (the devnet's own, with a booking width that holds their 170-slot window), and for preprod's timing a
booking width that holds the validity interval of its slow blocks.
-}
deployJourneyTerms :: DeployTiming -> RegistryTerms
deployJourneyTerms = \case
    HostedTiming -> checkpointJourneyTerms
    PreprodTiming ->
        devnetTerms
            { registryParameters = (registryParameters devnetTerms){bookingWidth = 70_000}
            }

-- | How many slots a validity interval of the journey spans.
deploySlots :: DeployTiming -> Integer
deploySlots = \case
    HostedTiming -> checkpointValiditySlots
    PreprodTiming -> 60

{- | A protocol-11 devnet whose wallet is split, with its socket and channels, and no
registry on it.
-}
stagedBareDevnet :: DeployTiming -> (FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnet timing = stagedBareDevnetWithin (if timing == PreprodTiming then 1_800 else 300)

{- | The same devnet, for a journey that has its own time: the seconds the whole journey may take, a
return waiting for the deadline of a request included.
-}
stagedBareDevnetWithin :: Int -> (FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnetWithin seconds action = stagedBareDevnetStarted seconds (const action)

-- | The same, for a journey that also wants the instant the node started, in POSIX milliseconds.
stagedBareDevnetStarted :: Int -> (Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedBareDevnetStarted seconds action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    gDir <- genesisDir
    withinSecs seconds "deployment withDevnet+socket" $
        withCardanoNode gDir $
            \sock startMs -> do
                lsq <- newLSQChannel 16
                ltxs <- newLTxSChannel 16
                client <- async $ runNodeClient devnetMagic sock lsq ltxs
                ( do
                        enactPV11Transition lsq ltxs
                        let provider = mkN2CProvider lsq
                        assertPV11Enacted provider
                        assertLivePv11Boundary provider
                        prepareWallet provider (mkN2CSubmitter ltxs) genesisAddr
                        action startMs sock lsq ltxs
                    )
                    `finally` cancel client

{- | Singular's development chain, behind the Koios-shaped provider the registry commands read, in place of the node-clients devnet: its launcher is
the executable the variable @KERI_SINGULAR_DEVNET@ names, started at protocol 11 or at its default, and the journeys' own node channels attach to
its private probe socket, which is what they are given as their socket. The provider's settings are written beside that socket, so that
'providerArgsFor' names them for any command of the journey. The chain's genesis wallet is split as the journeys expect.
-}
stagedFacadeDevnetStarted :: Bool -> Int -> (Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO a) -> IO a
stagedFacadeDevnetStarted protocolEleven seconds action = do
    hSetBuffering stdout LineBuffering
    hSetBuffering stderr LineBuffering
    launcher <-
        lookupEnv "KERI_SINGULAR_DEVNET" >>= maybe (fail "KERI_SINGULAR_DEVNET is not set: the launcher of Singular's development chain") pure
    inherited <- getEnvironment
    -- Singular's chain reads its genesis by the same variable the node client library's does: the one of the journeys is replaced for it
    singularGenesis <- lookupEnv "KERI_SINGULAR_GENESIS_DIR"
    scratch <- freshScratch "facade-devnet"
    let overridden = ["TMPDIR"] <> ["E2E_GENESIS_DIR" | Just _ <- [singularGenesis]]
        process =
            (Proc.proc launcher (if protocolEleven then ["--protocol-version", "11"] else []))
                { Proc.std_out = Proc.CreatePipe
                , Proc.env =
                    Just
                        ( [("TMPDIR", scratch)]
                            <> [("E2E_GENESIS_DIR", dir) | Just dir <- [singularGenesis]]
                            <> filter ((`notElem` overridden) . fst) inherited
                        )
                , Proc.cwd = Just scratch
                }
    withinSecs seconds "facade devnet" $
        Proc.withCreateProcess process $ \_ mout _ handle -> do
            out <- maybe (fail "facade devnet: no standard output") pure mout
            first <- withinSecs 600 "facade devnet settings" (hGetLine out)
            settings <- either fail pure (eitherDecodeStrict' (B8.pack first)) :: IO Value
            sock <- case settings of
                Object o | Just (String s) <- KeyMap.lookup "privateProbeSocket" o -> pure (Text.unpack s)
                _ -> fail ("facade devnet: no probe socket in its settings: " <> first)
            writeFile (takeDirectory sock </> "facade-settings.json") first
            lsq <- newLSQChannel 16
            ltxs <- newLTxSChannel 16
            client <- async $ runNodeClient devnetMagic sock lsq ltxs
            ( do
                    let provider = mkN2CProvider lsq
                    when protocolEleven (assertPV11Enacted provider)
                    assertChainTiming provider (singularGenesis <|> lookup "E2E_GENESIS_DIR" inherited)
                    prepareWallet provider (mkN2CSubmitter ltxs) genesisAddr
                    -- the genesis the chain runs on is the copy the launcher made and started: the journeys that evaluate locally read it, and the
                    -- instant it starts is the chain's own; the launcher names its run directory itself (a fresh name for each run), and the probe
                    -- socket it published lives in that directory
                    let runDirectory = takeDirectory sock
                    setEnv "E2E_GENESIS_DIR" runDirectory
                    started <- chainStartMs runDirectory
                    action started sock lsq ltxs
                )
                `finally` (cancel client >> Proc.terminateProcess handle >> maybe (unsetEnv "E2E_GENESIS_DIR") (setEnv "E2E_GENESIS_DIR") (lookup "E2E_GENESIS_DIR" inherited))

{- | A journey that measures time asks the chain it runs on to be the one it names (the variable is slot length in seconds and active-slot
coefficient, as @1:0.05@): the genesis the chain was given states both, and the chain forges: its tip slot advances
within a window, and no tip is later than the wall clock allows. A chain that was given another genesis, or forges nothing, stops the journey before anything is measured.
-}
assertChainTiming :: Provider IO -> Maybe FilePath -> IO ()
assertChainTiming provider genesisDirectory = do
    wanted <- lookupEnv "KERI_EXPECT_CHAIN_TIMING"
    forM_ wanted $ \spec -> do
        (slotLength, coefficient) <- case break (== ':') spec of
            (l, ':' : c) | [(l', "")] <- reads l, [(c', "")] <- reads c -> pure (l' :: Double, c' :: Double)
            _ -> fail ("KERI_EXPECT_CHAIN_TIMING is not <slot length>:<coefficient>: " <> spec)
        directory <- maybe (fail "the chain's genesis directory is not named") pure genesisDirectory
        genesis <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
        let stated key = case genesis of
                Object o | Just (Number n) <- KeyMap.lookup key o -> pure (realToFrac n :: Double)
                _ -> fail ("the genesis states no " <> show key)
        statedLength <- stated "slotLength"
        statedCoefficient <- stated "activeSlotsCoeff"
        unless (statedLength == slotLength && statedCoefficient == coefficient) $
            fail ("the chain's genesis states slot length " <> show statedLength <> " and active-slot coefficient " <> show statedCoefficient <> ", not " <> spec)
        -- the executing chain forges: its tip slot advances (a block of a later slot) twice within the window, and no tip slot is later than the
        -- wall clock allows at the slot length stated; a chain that forges nothing (the shared launcher does not, at this timing) stops here
        let tipSlot = do
                snapshot <- withinSecs 30 "chain tip" (queryLedgerSnapshot provider)
                let SlotNo n = ledgerTipSlot snapshot in pure (fromIntegral n :: Double)
            advances seen limit
                | limit <= (0 :: Int) = pure seen
                | otherwise = do
                    now' <- tipSlot
                    case seen of
                        (latest : _) | now' <= latest -> threadDelay 2_000_000 >> advances seen (limit - 1)
                        _ -> advances (now' : seen) (limit - 1) <* threadDelay 2_000_000
        startedMs <- nowMs
        first <- tipSlot
        seen <- advances [first] 150
        endedMs <- nowMs
        let seconds = fromIntegral (endedMs - startedMs) / 1_000 :: Double
        unless (length seen >= 3) $
            fail ("the chain forged " <> show (length seen - 1) <> " blocks of a later slot in " <> show seconds <> " seconds: it does not forge at slot length " <> show slotLength <> " and coefficient " <> show coefficient)
        unless (maximum seen * slotLength <= seconds + 30) $
            fail ("the chain's tip slot " <> show (maximum seen) <> " is later than " <> show seconds <> " seconds allow at a slot length of " <> show slotLength)

-- | The instant the chain started, in POSIX milliseconds, as the genesis the launcher gave the node states it.
chainStartMs :: FilePath -> IO Integer
chainStartMs directory = do
    genesis <- eitherDecodeFileStrict (directory </> "shelley-genesis.json") >>= either fail pure :: IO Value
    text <- case genesis of
        Object o | Just (String s) <- KeyMap.lookup "systemStart" o -> pure (Text.unpack s)
        _ -> fail "the chain's genesis states no systemStart"
    start <- iso8601ParseM text
    pure (floor (utcTimeToPOSIXSeconds start * 1_000))

{- | The provider flags of a command of a journey on that chain: its URL, its network, and the directory of its network time, as the chain
printed them. The socket is the one the journey was given.
-}
providerArgsFor :: FilePath -> IO [String]
providerArgsFor sock = do
    settings <- eitherDecodeFileStrict (takeDirectory sock </> "facade-settings.json") >>= either fail pure :: IO Value
    case settings of
        Object o
            | Just (String url) <- KeyMap.lookup "providerUrl" o
            , Just (String time) <- KeyMap.lookup "networkTimeDirectory" o ->
                pure ["--koios-url", Text.unpack url, "--network-magic", "42", "--network-time", Text.unpack time]
        _ -> fail "the facade devnet's settings name no provider"

-- | The settings of Singular's development chain's provider, for a runtime a journey opens itself (the builder's deployment of a historical registry, which the command no longer deploys).
facadeProviderSettings :: FilePath -> IO ProviderSettings
facadeProviderSettings sock = do
    settings <- eitherDecodeFileStrict (takeDirectory sock <> "/facade-settings.json") >>= either fail pure :: IO Value
    case settings of
        Object o
            | Just (String url) <- KeyMap.lookup "providerUrl" o
            , Just (String time) <- KeyMap.lookup "networkTimeDirectory" o
            , Just address <- providerAddress (Text.unpack url) ->
                pure
                    ProviderSettings
                        { providerUrl = address
                        , providerMagic = 42
                        , providerTokenFile = Nothing
                        , providerTimeDirectory = Just (Text.unpack time)
                        }
        _ -> fail "the facade devnet's settings name no provider"

-- | Every path under a directory, relative to it.
directoryTree :: FilePath -> IO [FilePath]
directoryTree root = do
    entries <- sort <$> Dir.listDirectory root
    concat
        <$> mapM
            ( \entry -> do
                isDirectory <- Dir.doesDirectoryExist (root </> entry)
                below <- if isDirectory then map (entry </>) <$> directoryTree (root </> entry) else pure []
                pure (entry : below)
            )
            entries

-- | The output a reference of the record names, as an input.
txInOfReference :: OutputReference -> TxIn
txInOfReference (OutputReference transaction index) =
    TxIn
        (TxId (unsafeMakeSafeHash (fromMaybe (error "txInOfReference: not a hash") (hashFromBytes transaction))))
        (TxIx (fromInteger index))

-- | The signing-key envelope of a devnet key.
signingKeyEnvelope :: SignKeyDSIGN Ed25519DSIGN -> String
signingKeyEnvelope key =
    "{\"type\":\"PaymentSigningKeyShelley_ed25519\",\"description\":\"devnet payment key\",\"cborHex\":\"5820"
        <> B8.unpack (convertToBase Base16 (rawSerialiseSignKey key))
        <> "\"}"
  where
    rawSerialiseSignKey = rawSerialiseSignKeyDSIGN

-- | The bech32 text of a test network address.
testAddressText :: Addr -> Either String String
testAddressText address = do
    hrp <- either (Left . show) Right (Bech32.humanReadablePartFromText "addr_test")
    -- an address with a stake part is longer than the 90 characters the strict encoder allows
    let encoded = Bech32.encodeLenient hrp (Bech32.dataPartFromBytes (serialiseAddr address))
    pure (Text.unpack encoded)

-- | A directory of its own under the temporary directory.
freshScratch :: String -> IO FilePath
freshScratch name = do
    base <- Dir.getTemporaryDirectory
    stamp <- getPOSIXTime
    let path = base </> (name <> "-" <> show (floor (stamp * 1_000_000) :: Integer))
    Dir.createDirectory path
    pure path

-- | The lovelace a wallet's plain address holds, and what sits at its seed address.
walletLovelace :: Provider IO -> Addr -> IO Integer
walletLovelace provider address = do
    plain <- withinSecs 30 "query wallet total" (queryUTxOs provider address)
    hidden <- withinSecs 30 "query seed-address total" (queryUTxOs provider (seedAddress address))
    pure (sum [unCoin (out ^. coinTxOutL) | (_, out) <- plain <> hidden])

{- | The installed @ckeri registry deploy@ on the devnet with the blueprint of the attested generation: the fact policy, the
change policy and the checkpoint validator are published as reference outputs that the node settles. Each output is read
back from the node by the output reference the record names, and must hold the script the library derives for that
policy from the seed the identity names, under the hash the record states. The journey prints each reference, hash and
size, and the command's own report.
-}
attestedDeployJourney :: Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
attestedDeployJourney _startedAt socket lsq ltxs = do
    blueprintPath <-
        lookupEnv "KERI_ATTESTED_BLUEPRINT" >>= maybe (fail "KERI_ATTESTED_BLUEPRINT not set") pure
    -- the chain of this journey forecasts at least as far as the checkpoint journeys' (offchain/flake.nix, wideWindowGenesis), so its registry has their booking width and every body of it is planned with their window
    assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    let provider = mkN2CProvider lsq
        terms = checkpointJourneyTerms{registryMaxEquivocators = Just 1}
        params' = registryParameters terms
    scratch <- freshScratch "attested-deploy"
    let workDir = scratch </> "work"
        keyFile = scratch </> "payment.skey"
    Dir.createDirectory workDir
    writeFile keyFile (signingKeyEnvelope genesisSignKey)
    -- the provider of the chain the journey was given, and the terms the command still takes: the deposit, the bond, the premium and the carrier are the release's
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let term name value = [name, show (value :: Integer)]
        args =
            ["registry", "deploy", "--blueprint", blueprintPath, "--signing-key", keyFile]
                <> providerFlags
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> ["--release-identity-out", "release-identity.json", "--reference-record-out", "reference-outputs.json"]
    (code, out, err) <-
        withinSecs 3_000 "ckeri registry deploy (attested)" $
            Proc.readCreateProcessWithExitCode
                (Proc.proc "ckeri" args)
                    { Proc.cwd = Just workDir
                    , Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)
                    }
                ""
    dbg ("ckeri registry deploy (attested) stdout:\n" <> out)
    dbg ("ckeri registry deploy (attested) stderr:\n" <> err)
    unless (code == ExitSuccess) $
        fail ("ckeri registry deploy of the attested generation failed: " <> show code)
    (identity, record) <-
        Files.readDeploymentFiles (workDir </> "release-identity.json") (workDir </> "reference-outputs.json")
            >>= either (fail . show) pure
    blueprint <- loadBlueprint blueprintPath >>= either fail pure
    -- a role that deployed nothing and holds none of the deployment's files names the registry by the state token the deploy printed and by the
    -- pinned blueprint, and reads the rest from the chain: the identity and every reference must be those the files hold
    token <- stateTokenOfReceipt out
    settings <- derivationProviderSettings socket
    built <- withRegistryProvider settings $ \ledger -> do
        (derivedIdentity, derivedRecord) <- deriveDeployment (providerDerivationAccess 42 ledger) blueprint token >>= either (fail . renderDerivationRefusal) pure
        unless (derivedIdentity == identity) $
            fail ("the derived release identity is not the deployed one:\n" <> show derivedIdentity <> "\n" <> show identity)
        unless (derivedRecord == record) $
            fail ("the derived reference record is not the deployed one:\n" <> show derivedRecord <> "\n" <> show record)
        dbg "derived from the state token alone: the release identity and every reference, equal to the deployment's"
        singularReadsTheRegistry ledger token identity
        attested <-
            either fail pure (deriveAttestedRegistryScripts terms (Rel.riSeed identity) blueprint)
        let policies = attestedPolicies attested
            scripts = attestedScripts attested
        factRef <- maybe (fail "the record names no fact policy") pure (Files.recordFactPolicy record)
        changeRef <- maybe (fail "the record names no change policy") pure (Files.recordChangePolicy record)
        let held label reference artifact = do
                let ix = txInOfReference (Files.scriptOutput reference)
                found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
                out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
                unless (out' ^. referenceScriptTxOutL == SJust (scriptOfProgram (artifactProgram artifact))) $
                    fail (label <> ": the output the record names does not hold the script the library derives")
                unless (Files.scriptHash reference == scriptHashBytes (artifactScriptHash artifact)) $
                    fail (label <> ": the hash the record states is not the hash of the derived script")
                let line =
                        label
                            <> ": output "
                            <> show ix
                            <> " policy "
                            <> hexOf (Files.scriptHash reference)
                            <> " program bytes "
                            <> show (SBS.length (artifactProgram artifact))
                dbg ("attested devnet: " <> line)
                pure (line, (ix, out'))
        (factLine, factOut) <- held "fact policy" factRef (attestationFact policies)
        (changeLine, changeOut) <- held "change policy" changeRef (attestationChange policies)
        (checkpointLine, checkpointRefOut) <- held "checkpoint validator" (Files.recordCheckpoint record) (scriptsCheckpoint scripts)
        unless (Rel.riCheckpointValidator identity == scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts))) $
            fail "the release identity does not name the attested checkpoint validator"
        -- the use: book and fold a registration into this registry, then settle the advance of its checkpoint with the fact and
        -- change references of the deployment
        env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
        let resolveRef label reference = do
                let ix = txInOfReference (Files.scriptOutput reference)
                found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
                out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
                pure (ix, out')
            resolveOutput label reference = do
                let ix = txInOfReference reference
                found <- withinSecs 30 (label <> ": query") (queryUTxOByTxIn provider (Set.singleton ix))
                out' <- requireJust (label <> ": the output the record names is not on the node") (Map.lookup ix found)
                pure (ix, out')
        applicationRef <- resolveRef "application" (Files.recordApplication record)
        stateRef <- resolveRef "state" (Files.recordState record)
        attestationRef <- resolveRef "booking attestation" (Files.recordAttestation record)
        hashProofRef <- resolveRef "hash proof" (Files.recordHashProof record)
        configurationOut <- resolveOutput "configuration" (Files.recordConfiguration record)
        let env =
                env0
                    { envWideValiditySlots = checkpointValiditySlots
                    , envApplicationReference = Just applicationRef
                    , envStateReference = Just stateRef
                    , envAttestationReference = Just attestationRef
                    , envHashProofReference = Just hashProofRef
                    , envConfiguration = Just configurationOut
                    }
        fixture <- getDataFileName "deployment-test/fixtures/keripy-joint-handover.cesr"
        bytes <- BS.readFile fixture
        opening <- either fail pure (parseInceptionExport bytes)
        unless (Rel.riMaxEquivocators identity == Just 1 && Tx.matchesJointConfiguration (deploymentOf env) (snd configurationOut)) $
            fail "the release identity and the deployed genesis must both bind F=1"
        booking <- bookRegistration env opening
        (foldTxId, _) <- foldRegistration env folderParty booking
        delivered <-
            pollOutput (envProvider env) foldTxId [0] (holdsCheckpointToken env (inceptionDatum opening))
                >>= requireJust "the delivered checkpoint did not settle"
        -- the registry derived again after the fold: the state it points at is the one holding the state token now, not the genesis state the fold consumed
        (_, derivedAfterFold) <- deriveDeployment (providerDerivationAccess 42 ledger) blueprint token >>= either (fail . renderDerivationRefusal) pure
        let stateAfterFold = Files.recordRegistryState derivedAfterFold
        unless (stateAfterFold /= Files.recordRegistryState record && derivedAfterFold == record{Files.recordRegistryState = stateAfterFold}) $
            fail ("the derivation after the fold does not point at the folded state, or changed something else:\n" <> show derivedAfterFold)
        foldedState <- withinSecs 30 "query the folded state" (queryUTxOByTxIn provider (Set.singleton (txInOfReference stateAfterFold)))
        unless (maybe False (holdsRegistryToken env (registryName (registryIdentity env))) (Map.lookup (txInOfReference stateAfterFold) foldedState)) $
            fail "the state the derivation points at after the fold does not hold the state token"
        (move, rotation) <-
            either (fail . show) pure $
                planAdvanceFor (Rel.riMaxEquivocators identity) bytes [reEventBytes (inceptionEvidence opening)] (envOwner env) delivered
        let created = rotationDatum rotation
        successorFacts <- requireJust "cannot rotate the folded inception" (rotatedLive (registeredFacts env opening (bookingValidity booking)) created)
        dbg ("protected registry F=1; genesis configuration " <> show (fst configurationOut) <> "; booking " <> show (fst (bookingOutput booking)) <> "; fold " <> show foldTxId)
        params <- withinSecs 30 "query the advance's protocol parameters" (queryProtocolParams provider)
        wallet <- withinSecs 30 "query the advance's wallet" (queryUTxOs provider (envOwner env))
        let deployment = Tx.RegistryDeployment Testnet terms scripts (Just policies) AnyAcceptedRotation
            references =
                Tx.AttestedReferences
                    { Tx.attestedCheckpointScript = checkpointRefOut
                    , Tx.attestedFactScript = factOut
                    , Tx.attestedConfiguration = Just configurationOut
                    , Tx.attestedChangeScript = changeOut
                    , Tx.attestedClaimScript = Nothing
                    }
            payer = Tx.Payer (envOwner env) wallet singularFundingRules
        lastBuilt <- newIORef Nothing
        submission <-
            submitTwoPassReported (ownerParty env) env "attested advance" $ \budgets -> do
                built <- either (fail . show) pure (Tx.advanceAttested params deployment references payer move Keep budgets)
                writeIORef lastBuilt (Just (fst built))
                pure built
        finalTx <- readIORef lastBuilt >>= requireJust "no advance was built"
        successor <-
            pollOutput (envProvider env) (submissionId submission) [0] (holdsCheckpointToken env created)
                >>= requireJust "the attested advance did not settle"
        unless (extractDatum (snd successor) == Just (V2 successorFacts)) $
            fail "the settled successor does not carry the datum the rotation writes"
        let MultiAsset minted = finalTx ^. bodyTxL . mintTxBodyL
            factPolicyId = PolicyID (artifactScriptHash (attestationFact policies))
            changePolicyId = PolicyID (artifactScriptHash (attestationChange policies))
            mintedUnder policy = maybe 0 (sum . Map.elems) (Map.lookup policy minted)
            referenceInputs = finalTx ^. bodyTxL . referenceInputsTxBodyL
        unless (mintedUnder factPolicyId == 1 && mintedUnder changePolicyId == 1) $
            fail ("the advance does not mint one attestation under each policy: " <> show (mintedUnder factPolicyId, mintedUnder changePolicyId))
        unless (all (`Set.member` referenceInputs) [fst checkpointRefOut, fst factOut, fst changeOut, fst configurationOut]) $
            fail "the advance does not read the published checkpoint, fact and change references"
        let useReport =
                [ "attested advance: transaction " <> show (submissionId submission) <> " signed bytes " <> show (submissionBytes submission)
                , "  spent checkpoint " <> show (fst delivered) <> ", successor " <> show (fst successor)
                , "  reference inputs " <> show (Set.toList referenceInputs)
                , "  fact policy " <> hexOf (scriptHashBytes (artifactScriptHash (attestationFact policies))) <> " minted " <> show (mintedUnder factPolicyId)
                , "  change policy " <> hexOf (scriptHashBytes (artifactScriptHash (attestationChange policies))) <> " minted " <> show (mintedUnder changePolicyId)
                , "  units " <> show (Map.toList (submissionUnits submission))
                ]
        mapM_ (dbg . ("attested devnet: " <>)) useReport
        lookupEnv "KERI_ATTESTED_REPORT_OUT" >>= \case
            Just path -> writeFile path (unlines ([factLine, changeLine, checkpointLine] <> useReport) <> "\nckeri stdout:\n" <> out)
            Nothing -> pure ()
        Dir.removeDirectoryRecursive scratch
    either (fail . Text.unpack) pure built

{- | Run the installed @ckeri registry deploy@ on the devnet from an empty directory, then
read only the two files it wrote: the registry it created is booked into by the
library's builders with one wallet and folded by another, and the checkpoint is delivered.
-}
registryDeployJourney :: DeployTiming -> Maybe Integer -> FilePath -> LSQChannel -> LTxSChannel -> IO ()
registryDeployJourney timing startedAt socket lsq ltxs = do
    blueprintPath <- resolveAttestedBlueprintPath
    -- the hosted run is on the chain whose forecast admits the wide window (offchain/flake.nix, wideWindowGenesis); the measurement at preprod's timing has its own chain and window
    when (timing == HostedTiming) $ assertGenesisAdmitsValidityWindow "E2E_GENESIS_DIR_PROTOCOL_11"
    let provider = mkN2CProvider lsq
        terms = (deployJourneyTerms timing){registryMaxEquivocators = Just 1}
        params' = registryParameters terms
        slots = deploySlots timing
        timeoutSeconds = if timing == PreprodTiming then 1_200 else 300 :: Int
    scratch <- freshScratch "registry-deploy"
    let workDir = scratch </> "work"
        keyFile = scratch </> "payment.skey"
        identityFile = workDir </> "release-identity.json"
        recordFile = workDir </> "reference-outputs.json"
    Dir.createDirectory workDir
    -- where the first deployment keeps its manifests: here they cannot be read
    let decoys = [workDir </> "deploy" </> "preprod" </> name | name <- ["m1-manifest.json", "board-manifest.json"]]
    mapM_ (Dir.createDirectoryIfMissing True) decoys
    decoysBefore <- directoryTree (workDir </> "deploy")
    writeFile keyFile (signingKeyEnvelope genesisSignKey)
    deployerBefore <- walletLovelace provider genesisAddr
    folderBefore <- walletLovelace provider folderAddress
    -- the provider of the chain the journey was given; the deposit, the bond, the premium and the carrier are the release's and no longer flags
    providerFlags <- providerArgsFor socket
    inherited <- getEnvironment
    let term name value = [name, show (value :: Integer)]
        args =
            ["registry", "deploy", "--blueprint", blueprintPath, "--signing-key", keyFile]
                <> providerFlags
                <> term "--max-equivocators" 1
                <> term "--registration-cost" (registrationCost params')
                <> term "--minimum-tip" (minimumTip params')
                <> term "--process-time" (processTime params')
                <> term "--booking-width" (bookingWidth params')
                <> ["--release-identity-out", "release-identity.json", "--reference-record-out", "reference-outputs.json"]
        runCkeri dir =
            withinSecs (timeoutSeconds * 10) "ckeri registry deploy" $
                Proc.readCreateProcessWithExitCode
                    (Proc.proc "ckeri" args){Proc.cwd = Just dir, Proc.env = Just (("XDG_STATE_HOME", scratch </> "state") : filter ((/= "XDG_STATE_HOME") . fst) inherited)}
                    ""
    validityControls
    deployStarted <- nowMs
    (code, out, err) <- runCkeri workDir
    deployFinished <- nowMs
    dbg ("ckeri registry deploy stdout:\n" <> out)
    dbg ("ckeri registry deploy stderr:\n" <> err)
    unless (code == ExitSuccess) $
        fail ("ckeri registry deploy failed: " <> show code)
    -- every transaction the command made carries a finite end: the ten identities of Singular's receipt, the bodies Singular saved under them, and
    -- the validity upper bound each body states (the check refuses a missing, mismatched or unbounded one: see 'validityControls')
    ends <- deploymentValidityEnds (scratch </> "state") out
    dbg ("the ten validity ends: " <> show ends)
    listing <- sort <$> Dir.listDirectory workDir
    decoysAfter <- directoryTree (workDir </> "deploy")
    unless (decoysAfter == decoysBefore) $
        fail "the command touched where the first deployment keeps its manifests"
    unless (listing == ["deploy", "reference-outputs.json", "release-identity.json", "singular.json"]) $
        fail ("the command left more or less than its two files and the settings file: " <> show listing)
    (identity, record) <-
        Files.readDeploymentFiles identityFile recordFile >>= either (fail . show) pure
    deployerAfter <- walletLovelace provider genesisAddr
    -- the terms the identity carries are the terms the command was given
    let identityTerms =
            RegistryTerms
                { registryCheckpointTerms =
                    CheckpointTerms
                        { termsNetwork = Rel.riNetwork identity
                        , termsDeposit = Rel.riDeposit identity
                        , termsFreezeBond = Rel.riFreezeBond identity
                        , termsPremium = Rel.riPremium identity
                        , termsClaim = fromMaybe Rel.releaseClaimTerms (Rel.riClaimTerms identity)
                        }
                , registryParameters = Rel.riApplicationParameters identity
                , registryMinimumAda = Rel.riMinimumAda identity
                , registryMaxEquivocators = Rel.riMaxEquivocators identity
                , registryTerminationCarrier = Rel.riTerminationCarrier identity
                }
    unless (identityTerms == terms) $
        fail ("the identity's terms are not the terms given: " <> show identityTerms)
    -- the library derives the registry again from the seed the identity names
    env0 <- mkCheckpointEnvAttested terms blueprintPath lsq ltxs (txInOfReference (Rel.riSeed identity))
    let scripts = envRegistry env0
        release = Rel.riRelease identity
    unless
        ( Consumer.rlApplicationPolicy release == scriptHashBytes (envApplicationHash env0)
            && Consumer.rlStatePolicy release == scriptHashBytes (envStateHash env0)
            && Rel.riCheckpointValidator identity == scriptHashBytes (envCheckpointHash env0)
            && Consumer.rlStatePolicy release == scriptsStateHash scripts
        )
        $ fail "the release identity does not name the scripts the library derives from its seed"
    let resolve label ref = do
            let ix = txInOfReference ref
            found <-
                withinSecs 30 (label <> ": query") $
                    queryUTxOByTxIn provider (Set.singleton ix)
            out' <- requireJust (label <> ": the output the record names is not on the chain") (Map.lookup ix found)
            pure (ix, out')
        scriptReference label sref = resolve label (Files.scriptOutput sref)
    applicationRef <- scriptReference "application" (Files.recordApplication record)
    stateRef <- scriptReference "state" (Files.recordState record)
    attestationRef <- scriptReference "booking attestation" (Files.recordAttestation record)
    hashProofRef <- scriptReference "hash proof" (Files.recordHashProof record)
    checkpointRef <- scriptReference "checkpoint validator" (Files.recordCheckpoint record)
    configurationOut <- resolve "configuration" (Files.recordConfiguration record)
    stateOut <- resolve "registry state" (Files.recordRegistryState record)
    forM_
        [ ("application", applicationRef, envApplicationScript env0)
        , ("state", stateRef, envStateScript env0)
        , ("booking attestation", attestationRef, envAttestationScript env0)
        , ("hash proof", hashProofRef, envHashProofScript env0)
        , ("checkpoint validator", checkpointRef, envCheckpointScript env0)
        ]
        $ \(label, (_, out'), script) ->
            unless (out' ^. referenceScriptTxOutL == SJust script) $
                fail (label <> ": the output the record names does not hold the script")
    unless (holdsRegistryToken env0 (registryName (registryIdentity env0)) (snd stateOut)) $
        fail "the registry state output does not hold the state token"
    unless (hasAsset (applicationPolicy env0) (configurationTokenName (registryIdentity env0)) (snd configurationOut)) $
        fail "the configuration record does not hold the configuration token"
    let env =
            env0
                { envWideValiditySlots = if timing == HostedTiming then checkpointValiditySlots else envWideValiditySlots env0
                , envApplicationReference = Just applicationRef
                , envStateReference = Just stateRef
                , envAttestationReference = Just attestationRef
                , envHashProofReference = Just hashProofRef
                , envConfiguration = Just configurationOut
                }
    -- a second registry of the same wallet and terms on the same chain: no credential is registered by either deployment,
    -- and what the first published is found, as the node holds it, and used. Only the two programs the second seed changes
    -- are published
    let secondDir = scratch </> "second"
    Dir.createDirectory secondDir
    (secondCode, secondOut, secondErr) <- runCkeri secondDir
    dbg ("second deployment stdout:\n" <> secondOut)
    dbg ("second deployment stderr:\n" <> secondErr)
    unless (secondCode == ExitSuccess) $
        fail ("the second ckeri registry deploy failed: " <> show secondCode)
    when (any ("reward credential" `isInfixOf`) [out, secondOut]) $
        fail "a deployment speaks of a reward credential: the attestation policy has none to register"
    (secondIdentity, secondRecord) <-
        Files.readDeploymentFiles (secondDir </> "release-identity.json") (secondDir </> "reference-outputs.json")
            >>= either (fail . show) pure
    unless (Rel.riSeed secondIdentity /= Rel.riSeed identity) $
        fail "the second registry was created from the first one's seed"
    secondReceipt <- case eitherDecodeStrict' (B8.pack secondOut) of
        Right (Object receipt) -> pure receipt
        _ -> fail "the second deployment printed no receipt"
    unless (KeyMap.lookup "steps" secondReceipt == Just (toJSON ["publish-change-policy", "publish-checkpoint-validator", "create-registry" :: String])) $
        fail ("the second deployment did not publish only what its seed changes: " <> show (KeyMap.lookup "steps" secondReceipt))
    let shared recorded =
            [ Files.scriptOutput (Files.recordApplication recorded)
            , Files.scriptOutput (Files.recordState recorded)
            , Files.scriptOutput (Files.recordAttestation recorded)
            , Files.scriptOutput (Files.recordHashProof recorded)
            ]
    unless (shared secondRecord == shared record) $
        fail "the second registry's record does not name the outputs the first one published"
    unless (Files.scriptOutput (Files.recordCheckpoint secondRecord) /= Files.scriptOutput (Files.recordCheckpoint record)) $
        fail "the second registry's checkpoint validator is not one of its own"
    -- the payer wallet books, a distinct wallet folds
    fixture <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5.cesr" >>= BS.readFile >>= either fail pure . parseInceptionExport
    -- the premint of the hash proof comes first: the booking spends it
    proofStarted <- nowMs
    proofTx <- withinSecs 90 "build hash-proof mint" (buildHashProofMintTx env (ownerParty env) fixture)
    proofId <- submitSettlingBy env (ownerParty env) "hash-proof mint" proofTx
    proofSubmitted <- nowMs
    proof <-
        pollOutput (envProvider env) proofId [0, 1] (hasAsset (envHashProofPolicy env) (Tx.inceptionProofName fixture))
            >>= requireJust "the hash-proof output did not settle"
    proofSettled <- nowMs
    -- this journey runs on Singular's chain with its own configured slot count (not the checkpoint genesis): it keeps that count
    (bookValidity, bookPlannedAt) <- tipValidityPlanned slots Nothing env "booking"
    let bookRecord = registrationRecord env fixture bookValidity
        approval' = Tx.approval bookRecord
    -- the same transaction, evaluated by the node and by the local evaluation the Koios commands use: the
    -- units are the same for every purpose (the hosted timing only: the genesis is the devnet's own)
    forM_ startedAt $ \startMs -> when (timing == HostedTiming) $ do
        (discovery, expected) <- bookingTx env fixture proof bookRecord bookValidity 0 Map.empty
        gDir <- genesisDir
        (nodeSays, localSays) <- evaluationsOf provider gDir startMs (addKeyWitness (partyKey (ownerParty env)) discovery)
        nodeUnits <- requireExactAllRight "evaluation parity: node" expected nodeSays
        localUnits <- requireExactAllRight "evaluation parity: local" expected localSays
        unless (nodeUnits == localUnits) $
            fail ("evaluation parity: the node gives " <> show nodeUnits <> " and the local evaluation " <> show localUnits)
        dbg ("evaluation parity: " <> show (Map.size nodeUnits) <> " purposes, the same units from both: " <> show nodeUnits)
    bookStarted <- nowMs
    bookId <-
        submissionId <$> submitTwoPassPlanned (Just bookPlannedAt) (ownerParty env) env "registration booking" (bookingTx env fixture proof bookRecord bookValidity 0)
    bookSubmitted <- nowMs
    bookedOut <-
        pollOutput (envProvider env) bookId [0] (hasAsset (applicationPolicy env) approval')
            >>= requireJust "the booking did not settle"
    bookSettled <- nowMs
    let booking = Booking{bookingOutput = bookedOut, bookingRecord = bookRecord, bookingValidity = bookValidity}
    deployerBooked <- walletLovelace provider genesisAddr
    (foldValidity', foldPlannedAt) <- tipValidityPlanned slots (Just (requestProcessDeadline bookRecord)) env "registration fold"
    let key = checkpointKey env fixture
        plan =
            FoldRequest
                { foldBooking = booking
                , foldRegistered = []
                , foldTerminated = []
                , foldState = Nothing
                , foldValidity = foldValidity'
                , foldParty = folderParty
                }
    foldStarted <- nowMs
    foldId <- submissionId <$> submitTwoPassPlanned (Just foldPlannedAt) folderParty env "registration fold" (buildFoldTx env plan)
    foldSubmitted <- nowMs
    (checkpointIn, checkpointOut) <-
        pollOutput (envProvider env) foldId [0] (holdsRegistrationToken env fixture)
            >>= requireJust "the fold did not settle"
    foldSettled <- nowMs
    snapshot <- withinSecs 30 "tip after the fold" (queryLedgerSnapshot (envProvider env))
    foldChainMs <- slotStartPosixMs env (ledgerTipSlot snapshot)
    unless (checkpointOut ^. addrTxOutL == roleAddress env Active) $
        fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (checkpointOut ^. coinTxOutL) == requestDeposit' env) $
        fail "the delivered checkpoint does not hold the committed deposit"
    unless (extractDatum checkpointOut == Just (V2 (registeredFacts env fixture bookValidity))) $
        fail "the delivered checkpoint does not carry the initial datum of the request"
    unless (holdsRegistrationToken env fixture checkpointOut) $
        fail "the delivered checkpoint does not hold the active token of its AID"
    (_, stateAfter) <- currentState env
    unless (inlineDatumOf stateAfter == Just (stateDatum (snd (registryProof [] [] key)))) $
        fail "the registry's root is not the root of the one registered key"
    deployerFolded <- walletLovelace provider genesisAddr
    folderAfter <- walletLovelace provider folderAddress
    -- a second booking of the same identity: the price of a duplicate
    duplicateProof <- mintHashProof env (ownerParty env) fixture
    (duplicateValidity, duplicatePlannedAt) <- tipValidityPlanned slots Nothing env "duplicate booking"
    let duplicateRecord = registrationRecord env fixture duplicateValidity
    duplicateId <-
        submissionId <$> submitTwoPassPlanned (Just duplicatePlannedAt) (ownerParty env) env "duplicate booking" (bookingTx env fixture duplicateProof duplicateRecord duplicateValidity 0)
    _ <-
        pollOutput (envProvider env) duplicateId [0] (hasAsset (applicationPolicy env) (Tx.approval duplicateRecord))
            >>= requireJust "the duplicate booking did not settle"
    deployerDuplicated <- walletLovelace provider genesisAddr
    let deadline = requestProcessDeadline bookRecord
        report =
            unlines
                [ "timing=" <> show timing
                , "deploy: started=" <> show deployStarted <> " finished=" <> show deployFinished <> " ms=" <> show (deployFinished - deployStarted)
                , "booking: started=" <> show bookStarted <> " submitted=" <> show bookSubmitted <> " settled=" <> show bookSettled
                , "premint: started=" <> show proofStarted <> " submitted=" <> show proofSubmitted <> " settled=" <> show proofSettled
                , "fold: started=" <> show foldStarted <> " submitted=" <> show foldSubmitted <> " settled=" <> show foldSettled
                , "booking validity ms: " <> show (lowerPosixMs bookValidity) <> ".." <> show (upperPosixMs bookValidity) <> " width=" <> show (upperPosixMs bookValidity - lowerPosixMs bookValidity) <> " bookingWidth=" <> show (bookingWidth params')
                , "fold validity ms: " <> show (lowerPosixMs foldValidity') <> ".." <> show (upperPosixMs foldValidity')
                , "process deadline ms: " <> show deadline <> " fold settled at chain ms: " <> show foldChainMs <> " inside=" <> show (foldChainMs <= deadline && upperPosixMs foldValidity' <= deadline)
                , "wallet deployer: before=" <> show deployerBefore <> " after-deploy=" <> show deployerAfter <> " after-booking=" <> show deployerBooked <> " after-fold=" <> show deployerFolded <> " after-duplicate=" <> show deployerDuplicated
                , "wallet folder: before=" <> show folderBefore <> " after-fold=" <> show folderAfter
                , "checkpoint: " <> show checkpointIn
                ]
    dbg report
    lookupEnv "KERI_DEPLOY_REPORT_OUT" >>= \case
        Just path -> writeFile path (report <> "\nckeri stdout:\n" <> out)
        Nothing -> pure ()
    Dir.removeDirectoryRecursive scratch

-- ---------------------------------------------------------------------
-- The installed commands book and fold
-- ---------------------------------------------------------------------

{- | The finite validity ends of the ten transactions of a deployment, from the receipt the command printed (one JSON document, the identities
of its transactions) and the bodies Singular saved under those identities in the journal below the state root: each body must decode, be
the transaction its identity names, and state a validity upper bound.
-}
deploymentValidityEnds :: FilePath -> String -> IO [Integer]
deploymentValidityEnds stateRoot out = do
    ids <- either fail pure (receiptTransactionIds out)
    files <- directoryTree stateRoot
    bodies <- forM ids $ \identity -> do
        path <- case [file | file <- files, ("submissions" </> identity <> ".cbor.hex") `isSuffixOf` file] of
            [one] -> pure (stateRoot </> one)
            found -> fail ("the saved body of " <> identity <> ": found in " <> show (length found) <> " files")
        saved <- B8.unpack . B8.strip <$> BS.readFile path
        tx <- either fail pure (decodeSavedBody identity saved)
        pure (identity, tx)
    either fail pure (validityEnds bodies)

-- | The ten distinct identities the receipt of a successful deployment names: every publication, the chunk-certificate policy included.
receiptTransactionIds :: String -> Either String [String]
receiptTransactionIds out = do
    value <- Bifunctor.first ("the deployment's output is not one JSON document: " <>) (eitherDecodeStrict' (B8.pack out))
    receipt <- case value of
        Object o -> Right o
        _ -> Left "the deployment's output is not a receipt object"
    unless (KeyMap.lookup "outcome" receipt == Just (String "success")) $
        Left "the receipt does not name a success"
    ids <- case KeyMap.lookup "transactions" receipt of
        Just (Array xs) -> traverse (\case String s -> Right (Text.unpack s); _ -> Left "a transaction identity is not text") (toList xs)
        _ -> Left "the receipt names no transactions"
    unless (length ids == 10 && nub ids == ids && all (\i -> length i == 64 && all (`elem` ("0123456789abcdef" :: String)) i) ids) $
        Left ("the receipt does not name ten distinct 64-hex identities: " <> show ids)
    Right ids

-- | A saved body: hexadecimal text of a complete transaction.
decodeSavedBody :: String -> String -> Either String ConwayTx
decodeSavedBody identity saved = do
    bytes <- Bifunctor.first (\failure -> "the saved body of " <> identity <> " is not hexadecimal: " <> failure) (convertFromBase Base16 (B8.pack saved) :: Either String BS.ByteString)
    Bifunctor.first (\failure -> "the saved body of " <> identity <> " does not decode: " <> show failure) (decodeFullAnnotator (eraProtVerHigh @ConwayEra) "Tx" decCBOR (BSL.fromStrict bytes))

{- | Each body is the transaction its identity names and states a validity upper bound: the slot, which must be positive. The ends in the order
of the identities.
-}
validityEnds :: [(String, ConwayTx)] -> Either String [Integer]
validityEnds = traverse one
  where
    one (identity, tx)
        | identityOf tx /= identity = Left ("the body saved under " <> identity <> " is the transaction " <> identityOf tx)
        | otherwise = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
            SJust (SlotNo slot) | slot > 0 -> Right (toInteger slot)
            bound -> Left ("the body of " <> identity <> " states no finite validity upper bound: " <> show bound)
    identityOf tx = takeWhile (/= '#') (requestText (TxIn (txIdTx tx) (TxIx 0)))

{- | The check of the validity ends, shown to refuse what it must: with the bodies of the real deployment it accepts them and refuses a receipt
of nine identities or of repeated ones, a body under another identity, a body without an upper bound, a bound of slot zero, an undecodable body
and a body that is not hexadecimal. Run before the deployment, on a transaction built here.
-}
validityControls :: IO ()
validityControls = do
    let identityOf tx = takeWhile (/= '#') (requestText (TxIn (txIdTx tx) (TxIx 0)))
        bounded slot = (mkBasicTx mkBasicTxBody :: ConwayTx) & bodyTxL . vldtTxBodyL .~ ValidityInterval SNothing (SJust (SlotNo slot))
        good = [bounded n | n <- [1 .. 10]]
        named = [(identityOf tx, tx) | tx <- good]
        refuses label = either (const (pure ())) (\_ -> fail ("the validity check accepted " <> label))
        receiptOf ids = "{\"outcome\":\"success\",\"transactions\":" <> show ids <> "}"
        sameIds = map fst named
    unless (validityEnds named == Right [1 .. 10]) $ fail "the validity check refused ten bounded bodies"
    unless (receiptTransactionIds (receiptOf sameIds) == Right sameIds) $ fail "the receipt check refused ten distinct identities"
    refuses "a receipt of nine identities" (receiptTransactionIds (receiptOf (take 9 sameIds)))
    refuses "a receipt of repeated identities" (receiptTransactionIds (receiptOf (take 9 sameIds <> [sameIds !! 8])))
    refuses "a receipt of a failure" (receiptTransactionIds ("{\"outcome\":\"partial\",\"transactions\":" <> show sameIds <> "}"))
    refuses "two JSON documents" (receiptTransactionIds (receiptOf sameIds <> receiptOf sameIds))
    refuses "a body under another identity" (validityEnds ((fst (named !! 1), bounded 1) : drop 1 named))
    let unbounded = (mkBasicTx mkBasicTxBody :: ConwayTx) & bodyTxL . vldtTxBodyL .~ ValidityInterval SNothing SNothing
    refuses "a body without a validity upper bound" (validityEnds ((identityOf unbounded, unbounded) : drop 1 named))
    let atZero = bounded 0
    refuses "a bound of slot zero" (validityEnds ((identityOf atZero, atZero) : drop 1 named))
    refuses "a body that is not hexadecimal" (decodeSavedBody "x" "not hex")
    refuses "an undecodable body" (decodeSavedBody "x" "00ff")
    case decodeSavedBody (identityOf (bounded 1)) (B8.unpack (convertToBase Base16 (BSL.toStrict (serialize (eraProtVerHigh @ConwayEra) (bounded 1))))) of
        Right tx | identityOf tx == identityOf (bounded 1) -> pure ()
        other -> fail ("a saved body does not decode back to its transaction: " <> fromLeft "another transaction" other)

-- | The settings of the chain of a role that holds no file of a deployment: the provider's URL and network time as the chain printed them.
derivationProviderSettings :: FilePath -> IO ProviderSettings
derivationProviderSettings = facadeProviderSettings

-- | The state token a deploy's receipt prints, as the public selector of its registry.
stateTokenOfReceipt :: String -> IO Asset
stateTokenOfReceipt out = case eitherDecodeStrict' (B8.pack out) of
    Right (Object receipt) | Just (String spelling) <- KeyMap.lookup "stateToken" receipt -> either (fail . Text.unpack) pure (parseStateToken spelling)
    _ -> fail ("the deploy's receipt prints no state token: " <> take 300 out)

-- | An output reference as the commands print and take it: @<transaction id>#<index>@.
requestText :: TxIn -> String
requestText (TxIn (TxId safeHash) (TxIx index)) =
    B8.unpack (convertToBase Base16 (hashToBytes (extractHash safeHash))) <> "#" <> show index

{- | Singular's own reader code over the registry the deployment created, read by asset as it reads: the locator, the configuration and the
state. Singular's reader accepts the locator (the state script's address, the locator token alone, the seed and the application the name
opens) and stops at the configuration, whose layout is KERI's own: it recognises only the five-term record of its reference application,
so the answer is the configuration it cannot recognise, not a refusal of the locator. The state is recognised by Singular's recogniser,
and the configuration by KERI's decoder. Each is shown able to fail: another application in the release makes the reader refuse the
locator, and no state output makes it find no state.
-}
singularReadsTheRegistry :: LedgerProvider NoWitness IO -> Asset -> Rel.ReleaseIdentity -> IO ()
singularReadsTheRegistry ledger (policy@(PolicyID statePolicy), name) identity = do
    let release = Rel.riRelease identity
        registry = Trie.RegistryIdentity (Trie.StatePolicyId (hashToBytes (scriptHashBytesOf statePolicy))) name
        applicationHash = PolicyID (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes (Consumer.rlApplicationPolicy release))))
        identityOf applicationBytes =
            Table.ApplicationIdentity
                { Table.appliedStatePolicy = Consumer.rlStatePolicy release
                , Table.applicationPolicy = applicationBytes
                , Table.applicationScript = Consumer.rlApplicationCredential release
                , Table.singularReleases = []
                , Table.applicationReleases = []
                }
        acquire :: (Session NoWitness IO -> IO (Either ReadFailure (Evidenced NoWitness a))) -> IO a
        acquire read' =
            latestSessionOf ledger 42 read' >>= \case
                Left failure -> fail ("the provider could not be read: " <> show failure)
                Right (Left failure) -> fail ("the provider could not be read: " <> show failure)
                Right (Right evidenced) -> pure (value evidenced)
        holding asset = acquire (\session -> outputs session (HoldingAsset asset))
    network <- acquire servedNetwork
    locator <- holding (policy, Preimage.locatorTokenName registry)
    configuration <- holding (applicationHash, Preimage.configurationTokenName registry)
    state <- holding (policy, name)
    let request = Reader.ReaderRequest{Reader.requestedNetwork = network, Reader.readerRegistry = registry, Reader.readerKey = BS.replicate 44 0x45}
        observation applicationBytes =
            Reader.ReaderObservation
                { Reader.observedNetwork = Reader.Complete network
                , Reader.observedRelease = Just (identityOf applicationBytes)
                , Reader.observedActiveOutputs = Reader.Complete []
                , Reader.observedLocator = Reader.Complete locator
                , Reader.observedConfiguration = Reader.Complete configuration
                , Reader.observedState = Reader.Complete state
                , Reader.observedTrie = Reader.ReadMissing
                }
    case Reader.readNeutralKey request (observation (Consumer.rlApplicationPolicy release)) of
        Reader.Unavailable Reader.ConfigurationRead Reader.ConfigurationNotRecognized -> pure ()
        other -> fail ("Singular's reader did not accept the locator and stop at the configuration it does not recognise: " <> show other)
    case Reader.readNeutralKey request (observation (BS.replicate 28 0x0f)) of
        Reader.Refused (Reader.LocatorForeignApplication _ _) -> pure ()
        other -> fail ("the control failed: another application did not make Singular's reader refuse the locator: " <> show other)
    case state of
        [pair] -> unless (isJustRoot (Reader.recognizeReaderState (identityOf (Consumer.rlApplicationPolicy release)) registry pair)) $ fail "Singular's reader does not recognise the registry's state"
        other -> fail ("the registry has not exactly one state output: " <> show (length other))
    case configuration of
        [(_, out)] -> unless (fmap fst (inlineDatumOf out >>= configurationRecord) == Just (Rel.riApplicationParameters identity)) $ fail "KERI's decoder does not read the registry's configuration record"
        other -> fail ("the registry has not exactly one configuration record: " <> show (length other))
    dbg "Singular's reader accepts the registry's locator and recognises its state; KERI's decoder reads its configuration record"
  where
    isJustRoot = isJust
    scriptHashBytesOf (ScriptHash h) = h
