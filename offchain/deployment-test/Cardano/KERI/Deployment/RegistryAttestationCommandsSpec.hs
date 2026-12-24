{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAttestationCommandsSpec
Description : the attestation commands over a registry on a chain that keeps its outputs: mint, read and burn (#731)

A registry deployed by the library's own deployment, a checkpoint planted at its checkpoint address whose datum is the one the inception's key state gives, the
policy published by the publication the command makes, and the witnesses' replies signed here from seeds the test holds. The chain keeps its unspent outputs and
refuses what does not balance; it runs no script, so what the policy accepts is the devnet's (the journey of the installed command) and the policy's own vectors.

Every expected value is spelled here from the text of the inception and the replies the test signed: the facts of the attestation, the datum that holds them, the
age, and the verdict on whether it names the checkpoint's state. The reading is judged on what the chain holds, not on what the mint returned.
-}
module Cardano.KERI.Deployment.RegistryAttestationCommandsSpec (
    spec,
    Registered (..),
    registered,
    readerOver,
    runtimeIn,
    repliesFrom,
    tipStartMs,
    factsOf,
    inceptionSpec,
    witnessSeeds,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (OutputReference (..), RegistryIdentity (..), activeTokenName, stateTokenName)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), liveOfInception)
import Cardano.KERI.AID.Freshness (Attestation (..), Keys (..), PresentedAttestation (..), attestationDomain, attestationName)
import Cardano.KERI.AID.Freshness.Mint (MintRefusal (..))
import Cardano.KERI.Deployment.AttestationReplies (replyStream, stateOfInception)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rule (..), inception, keyText, publicRaw)
import Cardano.KERI.Deployment.Registry.Attestation
import Cardano.KERI.Deployment.Registry.Chain (RegistryRuntime (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Command.Attestation (renderObserved)
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..))
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (AttestationContext (..), AttestationError (CheckpointNotRead, ReplyStreamRefused), OutputReader, contextOfDeployment, unitsOf)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), seedOf)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL, outputsTxBodyL, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (Datum (..), TxOut, datumTxOutL, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (scriptTxWitsL)
import Cardano.Ledger.BaseTypes (Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Credential (Credential (KeyHashObj), StakeReference (StakeRefNull))
import Cardano.Ledger.Hashes (KeyHash (..), ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Provider (SlotNo (..))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Short qualified as SBS
import Data.Char (toLower)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', readIORef)
import Data.List (isPrefixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust)
import Data.Word (Word8)
import KERI.CESR (qb64Verkey)
import KERI.CESR.Qualified (codeD)
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import PlutusTx.Builtins.Internal (BuiltinData (..))
import PlutusTx.IsData.Class (toBuiltinData)
import Singular.Registry.LedgerProvider (OutputQuery (..), ReadFailure (..))
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The registry, the identifier and the replies
-- ---------------------------------------------------------------------------

witnessSeeds :: [Word8]
witnessSeeds = [20 .. 31]

inceptionSpec :: Inception
inceptionSpec = Inception [1] (Count 1) [2] (Count 1) witnessSeeds 9 []

-- | The slot the tip is at and how many slots past it the transactions of the commands are valid until.
tipSlot, validForSlots :: Integer
tipSlot = 10_000
validForSlots = 200

-- | A world with the attestation policy published and the identifier's checkpoint at the registry's checkpoint address.
data Registered = Registered
    { rgWorld :: World
    , rgDeployment :: RegistryDeployment
    , rgRecord :: AttestationPolicyRecord
    , rgMade :: Made
    , rgExport :: InceptionExport
    , rgCheckpoint :: TxIn
    }

runtimeIn :: World -> RegistryRuntime
runtimeIn world = (runtimeOf noFaults world){rtValidityEnd = pure (EndAt (SlotNo (fromInteger (tipSlot + validForSlots))))}

-- | The instant the tip's slot starts, in POSIX milliseconds, and the last instant the commands' transactions are valid until.
tipStartMs, upperMs :: World -> Integer
tipStartMs world = slotStart (worldSlotMs world) tipSlot
upperMs world = slotStart (worldSlotMs world) (tipSlot + validForSlots)

registered :: IO Registered
registered = do
    world <- newAttestedWorld 1_000
    deployment <- worldDeployment world
    published <-
        publishPolicy
            (runtimeIn world)
            (const (pure ()))
            PublishRequest{publishBlueprint = worldBlueprint world, publishDeployment = deployment, publishPayer = walletAddress}
            >>= either (fail . show) pure
    let made = inception inceptionSpec
    export <- either fail pure (parseInceptionExport (madeMessage made))
    let ref = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xc7))))) (TxIx 0)
    plant world ref (checkpointOutput world (madeAid made) (checkpointDatumOf export 0))
    pure (Registered world deployment (publishedRecord published) made export ref)

-- | Put an output on the chain, as the chain would hold it.
plant :: World -> TxIn -> TxOut ConwayEra -> IO ()
plant world ref out = modifyIORef' (worldChain world) $ \chain -> chain{chainOutputs = Map.insert ref out (chainOutputs chain)}

-- | The datum of the checkpoint of an inception, at the given sequence: only the sequence moves, so the keys of the establishment stay.
checkpointDatumOf :: InceptionExport -> Integer -> PLC.Data
checkpointDatumOf export sequenceNumber =
    case toBuiltinData (V2 (liveOfInception (BS.replicate 29 0x01) 0 (inceptionDatum export) (inceptionQualified export))) of
        BuiltinData datum -> withSequence datum
  where
    withSequence = \case
        PLC.Constr 1 [PLC.Constr 0 (aid : _ : rest)] -> PLC.Constr 1 [PLC.Constr 0 (aid : PLC.I sequenceNumber : rest)]
        other -> other

-- | An output at the checkpoint address that holds the active token of the identifier, with the datum.
checkpointOutput :: World -> ByteString -> PLC.Data -> TxOut ConwayEra
checkpointOutput world aid datum =
    mkBasicTxOut (checkpointAddressOf world) (MaryValue (Coin 1_012_000_000) (MultiAsset (Map.singleton statePolicy (Map.singleton token 1))))
        & datumTxOutL .~ mkInlineDatum datum
  where
    registry = registryOf world
    statePolicy = PolicyID (ScriptHash (fromJust (hashFromBytes (registryStatePolicy registry))))
    token = AssetName (SBS.toShort (activeTokenName registry aid))

-- | The replies of the twelve witnesses to the state of the inception, answered one after another from the given instant.
repliesFrom :: Made -> Integer -> ByteString
repliesFrom made from =
    BS.concat [replyStream (stateOfInception inceptionSpec made) w (from + 100 * i) (from - 3_600_000) | (i, w) <- zip [0 ..] witnessSeeds]

mintRequestOf :: Registered -> ByteString -> MintRequest
mintRequestOf r stream =
    MintRequest
        { mintBlueprint = worldBlueprint (rgWorld r)
        , mintDeployment = rgDeployment r
        , mintRecord = rgRecord r
        , mintAid = madeAid (rgMade r)
        , mintReplies = stream
        , mintPayer = walletAddress
        }

-- | The registry's name, which the facts of an attestation carry: the registry's seed and the application, as the policy rebuilds it.
registryNameOf :: Registered -> ByteString
registryNameOf r = stateTokenName (seedOf (rgDeployment r)) (acApplicationPolicy (contextOfDeployment (rgDeployment r)))

{- | The facts of the attestation of the inception's replies, spelled from the text the inception was made from: the sequence and digest of the inception, its
establishment, its key and the commitment to its next key, each with the threshold of one, the oldest reply's date and the number of replies.
-}
factsOf :: Registered -> Integer -> Integer -> PresentedAttestation
factsOf r attestedAt count =
    PresentedAttestation
        { paRegistry = registryNameOf r
        , paAid = madeAid (rgMade r)
        , paAttestation =
            Attestation
                { atS = 0
                , atD = madeDigest (rgMade r)
                , atEe = 0
                , atK = Keys [keyText codeD 1] (PLC.Constr 0 [PLC.I 1])
                , atN = Keys [blake3Hash (qb64Verkey (publicRaw 2))] (PLC.Constr 0 [PLC.I 1])
                , atAttestedAt = attestedAt
                , atCount = count
                }
        }

-- | The record of those facts as a datum, spelled out field by field and not by the library's encoder.
datumOf :: Registered -> Integer -> Integer -> PLC.Data
datumOf r attestedAt count =
    PLC.Constr
        0
        [ PLC.B attestationDomain
        , PLC.B (registryNameOf r)
        , PLC.B (madeAid (rgMade r))
        , PLC.I 0
        , PLC.B (madeDigest (rgMade r))
        , PLC.I 0
        , PLC.Constr 0 [PLC.List [PLC.B (keyText codeD 1)], PLC.Constr 0 [PLC.I 1]]
        , PLC.Constr 0 [PLC.List [PLC.B (blake3Hash (qb64Verkey (publicRaw 2)))], PLC.Constr 0 [PLC.I 1]]
        , PLC.I attestedAt
        , PLC.I count
        ]

-- | The provider's answers over the chain the world keeps: the outputs holding an asset and those holding any asset of a policy.
readerOver :: World -> OutputReader IO
readerOver world query = do
    chain <- readIORef (worldChain world)
    let outputs = Map.toList (chainOutputs chain)
        heldUnder policy out = [name | (name, quantity) <- unitsOf policy out, quantity > 0]
    pure $ case query of
        HoldingAsset (policy, AssetName name) -> Right [held | held@(_, out) <- outputs, SBS.fromShort name `elem` heldUnder policy out]
        HoldingPolicy policy -> Right [held | held@(_, out) <- outputs, not (null (heldUnder policy out))]
        other -> Left (BackendReadFailure ("the chain answers asset and policy queries only: " <> show' other))
  where
    show' = const "another query"

-- | What the read of the identifier's attestations finds, over the world, at the given instant.
observedAt :: Registered -> Integer -> IO (Either AttestationRefusal Observed)
observedAt r now =
    readAttestations (readerOver (rgWorld r)) (pure now) constants (seedOf (rgDeployment r)) (madeAid (rgMade r)) (attestationPolicy (rgRecord r))
  where
    constants = contextOfDeployment (rgDeployment r)

policyIdOf :: Registered -> PolicyID
policyIdOf = PolicyID . ScriptHash . fromJust . hashFromBytes . attestationPolicy . rgRecord

spec :: Spec
spec = describe "#731 the attestation commands over a registry" $ do
    mintSpec
    readSpec
    burnSpec

-- ---------------------------------------------------------------------------
-- Mint
-- ---------------------------------------------------------------------------

mintSpec :: Spec
mintSpec = describe "mint" $ do
    it "mints the attestation of the replies of the identifier's twelve witnesses: one token of the name of the facts, and the record of the facts as its datum" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
        minted <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        let expected = factsOf r from 12
        mintedFacts minted `shouldBe` expected
        mintedName minted `shouldBe` attestationName expected
        mintedReplies minted `shouldBe` 12
        mintedUpperMs minted `shouldBe` upperMs (rgWorld r)
        txs <- accepted (rgWorld r)
        case reverse txs of
            tx : _ -> do
                transactionId tx `shouldBe` mintedTransaction minted
                let outputs = toList (tx ^. bodyTxL . outputsTxBodyL)
                    holding = [out | out <- outputs, not (null (unitsOf (policyIdOf r) out))]
                map inlineDatumOf holding `shouldBe` [Just (datumOf r from 12)]
                [unitsOf (policyIdOf r) out | out <- holding] `shouldBe` [[(mintedName minted, 1)]]
                mintedOutput minted `shouldBe` TxIn (transactionId tx) (TxIx 0)
            [] -> expectationFailure "nothing was submitted"
    it "refuses, before it builds, replies of a state other than the checkpoint's, with the Lean's name, and sends nothing" $ do
        r <- registered
        -- the checkpoint has advanced to sequence one: the replies are of the inception
        plant (rgWorld r) (rgCheckpoint r) (checkpointOutput (rgWorld r) (madeAid (rgMade r)) (checkpointDatumOf (rgExport r) 1))
        sentBefore <- submissionsMade (rgWorld r)
        outcome <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) (tipStartMs (rgWorld r) - 30_000)))
        outcome `shouldBe` Left (AttestationRefused (PolicyRefused NotCheckpointState))
        submissionsMade (rgWorld r) `shouldReturn` sentBefore
    it "refuses replies dated after the last valid instant of its transaction, as future dated" $ do
        r <- registered
        sentBefore <- submissionsMade (rgWorld r)
        outcome <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) (upperMs (rgWorld r) + 10_000)))
        outcome `shouldBe` Left (AttestationRefused (PolicyRefused FutureDated))
        submissionsMade (rgWorld r) `shouldReturn` sentBefore
    it "refuses by name what is not a stream of replies, the replies of another identifier, an identifier with no checkpoint, and a node with no usable window" $ do
        r <- registered
        sentBefore <- submissionsMade (rgWorld r)
        let run = mintFromReplies (runtimeIn (rgWorld r)) (const (pure ()))
            from = tipStartMs (rgWorld r) - 30_000
            refusedAs wanted = either wanted (const False)
        garbled <- run (mintRequestOf r "not a stream of replies")
        garbled `shouldSatisfy` refusedAs (\case AttestationRefused (BuilderRefused (ReplyStreamRefused _)) -> True; _ -> False)
        other <- run (mintRequestOf r (repliesFrom (rgMade r) from)){mintAid = BS.replicate 44 0x45}
        other `shouldSatisfy` refusedAs (\case AttestationRefused (CheckpointRefused _) -> True; _ -> False)
        windowless <- mintFromReplies ((runtimeIn (rgWorld r)){rtValidityEnd = pure NoUsableWindow}) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from))
        windowless `shouldBe` Left (AttestationRefused NoValidityWindow)
        submissionsMade (rgWorld r) `shouldReturn` sentBefore
    it "refuses a record that is not the registry's policy, another network's, or of an output that is gone or holds no script, before anything is built" $ do
        r <- registered
        sentBefore <- submissionsMade (rgWorld r)
        let from = tipStartMs (rgWorld r) - 30_000
            request = mintRequestOf r (repliesFrom (rgMade r) from)
            reference = case attestationReference (rgRecord r) of
                OutputReference tx ix -> TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes tx)))) (TxIx (fromInteger ix))
            record = rgRecord r
        anotherPolicy <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) request{mintRecord = record{attestationPolicy = BS.replicate 28 0x11}}
        anotherPolicy `shouldSatisfy` either (\case AttestationRefused (RecordOfAnotherPolicy recorded _) -> recorded == BS.replicate 28 0x11; _ -> False) (const False)
        anotherNetwork <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) request{mintRecord = record{attestationNetwork = 1}}
        anotherNetwork `shouldBe` Left (AttestationRefused (RecordOfAnotherNetwork 1 0))
        -- the output holds no script: another output of the same address in its place
        plant (rgWorld r) reference (mkBasicTxOut walletAddress (MaryValue (Coin 5_000_000) mempty))
        noScript <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) request
        noScript `shouldBe` Left (AttestationRefused (ReferenceHoldsAnotherScript reference))
        removeOutput (rgWorld r) reference
        gone <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) request
        gone `shouldBe` Left (AttestationRefused (ReferenceNotOnChain reference))
        submissionsMade (rgWorld r) `shouldReturn` sentBefore

-- ---------------------------------------------------------------------------
-- Read
-- ---------------------------------------------------------------------------

readSpec :: Spec
readSpec = describe "read" $ do
    it "finds nothing before a mint, and the minted attestation after it, with its facts, its age and that it names the checkpoint's state" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
            now = from + 45_000
        observedAt r now >>= \case
            Right observed -> observedReports observed `shouldBe` []
            Left refusal -> expectationFailure (show refusal)
        minted <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        observedAt r now >>= \case
            Right observed -> do
                observedCheckpoint observed `shouldBe` rgCheckpoint r
                observedSequence observed `shouldBe` 0
                observedReports observed
                    `shouldBe` [ Reported
                                    { reportedName = mintedName minted
                                    , reportedOutput = mintedOutput minted
                                    , reportedFacts = factsOf r from 12
                                    , reportedAgeMs = 45_000
                                    , reportedNamesState = True
                                    }
                               ]
            Left refusal -> expectationFailure (show refusal)
        -- an hour later the same attestation is an hour older
        observedAt r (now + 3_600_000) >>= \case
            Right observed -> map reportedAgeMs (observedReports observed) `shouldBe` [3_645_000]
            Left refusal -> expectationFailure (show refusal)
    it "reports an attestation of the state before the checkpoint advanced as no longer naming the state, and one of the state after as naming it" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
        _ <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        -- the establishment of the checkpoint moves: its sequence is one, and the facts say sequence zero
        plant (rgWorld r) (rgCheckpoint r) (checkpointOutput (rgWorld r) (madeAid (rgMade r)) (checkpointDatumOf (rgExport r) 1))
        observedAt r (from + 1_000) >>= \case
            Right observed -> do
                observedSequence observed `shouldBe` 1
                map reportedNamesState (observedReports observed) `shouldBe` [False]
            Left refusal -> expectationFailure (show refusal)
    it "reports a token only when its datum is the record that hashes to its name, for this identifier in this registry" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
            policy = policyIdOf r
            heldBy ref datum name = plant (rgWorld r) ref (mkBasicTxOut walletAddress (MaryValue (Coin 20_000_000) (MultiAsset (Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) 1)))) & datumTxOutL .~ mkInlineDatum datum)
            at n = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n))))) (TxIx 0)
            right = datumOf r from 12
            rightName = attestationName (factsOf r from 12)
            elsewhere = (factsOf r from 12){paAid = BS.replicate 44 0x45}
        -- the right record under the right name, then the same record under another name, a datum that is not a record, the record of another identifier under its own name
        heldBy (at 0xa1) right rightName
        heldBy (at 0xa2) right (BS.replicate 32 0x99)
        heldBy (at 0xa3) (PLC.I 7) (BS.replicate 32 0x98)
        heldBy (at 0xa4) (datumOfFacts elsewhere) (attestationName elsewhere)
        observedAt r (from + 1_000) >>= \case
            Right observed -> map reportedOutput (observedReports observed) `shouldBe` [at 0xa1]
            Left refusal -> expectationFailure (show refusal)
    it "prints every fact on a line of its own, the next-key digests as hexadecimal and nothing a terminal would take for itself: bytes that are not text are shown as hexadecimal" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
        _ <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        observed <- observedAt r (from + 45_000) >>= either (fail . show) pure
        let printed = renderObserved (addressOf "http://provider") "the-identifier" (attestationPolicy (rgRecord r)) observed
            field label = [drop (length label + 2) line | line <- printed, (label <> ": ") `isPrefixOf` line]
        field "attestations" `shouldBe` ["1"]
        field "attestation-next-keys" `shouldBe` [map toLower (concatMap (\byte -> [hexDigit (byte `div` 16), hexDigit (byte `mod` 16)]) (BS.unpack (blake3Hash (qb64Verkey (publicRaw 2)))))]
        field "attestation-keys" `shouldBe` [B8.unpack (keyText codeD 1)]
        field "attestation-age" `shouldBe` ["45000"]
        printed `shouldSatisfy` all (all (\c -> c >= ' ' && c <= '~'))
        -- a key that is not text is shown as hexadecimal, as the datum of a token is no authority over what a terminal receives
        let odd' = observed{observedReports = [report{reportedFacts = (reportedFacts report){paAttestation = (paAttestation (reportedFacts report)){atK = Keys [BS.pack [0x01, 0xb5, 0xff]] (PLC.I 1)}}} | report <- observedReports observed]}
        field' "attestation-keys" (renderObserved (addressOf "http://u") "i" (attestationPolicy (rgRecord r)) odd') `shouldBe` ["0x01b5ff"]
    it "refuses a registry's identifier that has no checkpoint, and a read the provider cannot answer, by name" $ do
        r <- registered
        absent <- readAttestations (readerOver (rgWorld r)) (pure 0) (contextOfDeployment (rgDeployment r)) (seedOf (rgDeployment r)) (BS.replicate 44 0x45) (attestationPolicy (rgRecord r))
        absent `shouldSatisfy` either (\case CheckpointRefused _ -> True; _ -> False) (const False)
        down <- readAttestations (\_ -> pure (Left (BackendReadFailure "down"))) (pure 0) (contextOfDeployment (rgDeployment r)) (seedOf (rgDeployment r)) (madeAid (rgMade r)) (attestationPolicy (rgRecord r))
        down `shouldSatisfy` either (\case CheckpointRefused (CheckpointNotRead _) -> True; _ -> False) (const False)
  where
    field' label printed = [drop (length label + 2) line | line <- printed, (label <> ": ") `isPrefixOf` line]
    hexDigit n = "0123456789abcdef" !! fromIntegral n
    datumOfFacts PresentedAttestation{paRegistry = registry, paAid = aid, paAttestation = a} =
        PLC.Constr
            0
            [ PLC.B attestationDomain
            , PLC.B registry
            , PLC.B aid
            , PLC.I (atS a)
            , PLC.B (atD a)
            , PLC.I (atEe a)
            , PLC.Constr 0 [PLC.List (map PLC.B (keyDigests (atK a))), keyThreshold (atK a)]
            , PLC.Constr 0 [PLC.List (map PLC.B (keyDigests (atN a))), keyThreshold (atN a)]
            , PLC.I (atAttestedAt a)
            , PLC.I (atCount a)
            ]

-- ---------------------------------------------------------------------------
-- Burn
-- ---------------------------------------------------------------------------

burnSpec :: Spec
burnSpec = describe "burn" $ do
    it "burns the attestation the payer holds: the unit is gone from the chain, the published script is read by reference and none is carried" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
        minted <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        burnt <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (mintedName minted)) >>= either (fail . show) pure
        txs <- accepted (rgWorld r)
        case reverse txs of
            tx : _ -> do
                transactionId tx `shouldBe` burntTransaction burnt
                -- the unit is burnt, once, and the transaction reads the published script as a reference input and carries none
                tx ^. bodyTxL . mintTxBodyL `shouldBe` MultiAsset (Map.singleton (policyIdOf r) (Map.singleton (AssetName (SBS.toShort (mintedName minted))) (-1)))
                (referenceOf r `elem` (tx ^. bodyTxL . referenceInputsTxBodyL)) `shouldBe` True
                Map.null (tx ^. witsTxL . scriptTxWitsL) `shouldBe` True
                -- a bundle for an external signer needs a finite upper bound on every body: the burn ends where the node says it can
                invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) `shouldBe` SJust (SlotNo (fromInteger (tipSlot + validForSlots)))
            [] -> expectationFailure "nothing was submitted"
        held <- Map.elems . chainOutputs <$> readIORef (worldChain (rgWorld r))
        [out | out <- held, not (null (unitsOf (policyIdOf r) out))] `shouldSatisfy` (not . any (\out -> (mintedName minted, 1) `elem` unitsOf (policyIdOf r) out))
        -- read finds none
        observedAt r (from + 5_000) >>= \case
            Right observed -> observedReports observed `shouldBe` []
            Left refusal -> expectationFailure (show refusal)
    it "refuses by name, before it builds, a unit the payer does not hold: another name, another holder, and burnt already" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
        minted <- mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
        sentBefore <- submissionsMade (rgWorld r)
        other <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (BS.replicate 32 0x99))
        other `shouldBe` Left (AttestationRefused (NothingHeld (BS.replicate 32 0x99)))
        -- the token is held by another wallet: the payer's burn names a unit it does not hold
        let elsewhere = walletAddressOf 0x55
        stranger <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (mintedName minted)){burnPayer = elsewhere}
        stranger `shouldBe` Left (AttestationRefused (NothingHeld (mintedName minted)))
        submissionsMade (rgWorld r) `shouldReturn` sentBefore
        _ <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (mintedName minted)) >>= either (fail . show) pure
        again <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (mintedName minted))
        again `shouldBe` Left (AttestationRefused (NothingHeld (mintedName minted)))
    it "burns one unit, as the model's burn removes one token: two units in two outputs leave one, which read still finds, and then none" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
            name = attestationName (factsOf r from 12)
            mint = mintFromReplies (runtimeIn (rgWorld r)) (const (pure ())) (mintRequestOf r (repliesFrom (rgMade r) from)) >>= either (fail . show) pure
            burn = burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r name)
        _ <- mint
        _ <- mint
        unitsOnChain r name `shouldReturn` 2
        _ <- burn >>= either (fail . show) pure
        unitsOnChain r name `shouldReturn` 1
        observedAt r (from + 5_000) >>= \case
            Right observed -> map reportedName (observedReports observed) `shouldBe` [name]
            Left refusal -> expectationFailure (show refusal)
        _ <- burn >>= either (fail . show) pure
        unitsOnChain r name `shouldReturn` 0
        burn `shouldReturn` Left (AttestationRefused (NothingHeld name))
    it "burns one unit of an output that holds two, and the unit left stays in an output with its datum, which read finds" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
            facts = factsOf r from 12
            name = attestationName facts
            twoUnits = mkBasicTxOut walletAddress (MaryValue (Coin 20_000_000) (MultiAsset (Map.singleton (policyIdOf r) (Map.singleton (AssetName (SBS.toShort name)) 2)))) & datumTxOutL .~ mkInlineDatum (datumOf r from 12)
        plant (rgWorld r) (TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xb7))))) (TxIx 0)) twoUnits
        unitsOnChain r name `shouldReturn` 2
        _ <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r name) >>= either (fail . show) pure
        unitsOnChain r name `shouldReturn` 1
        observedAt r (from + 5_000) >>= \case
            Right observed -> map reportedFacts (observedReports observed) `shouldBe` [facts]
            Left refusal -> expectationFailure (show refusal)
    it "burns the last unit of an output that also holds an unrelated token: the token returns in an output with no datum" $ do
        r <- registered
        let from = tipStartMs (rgWorld r) - 30_000
            facts = factsOf r from 12
            name = attestationName facts
            other = PolicyID (ScriptHash (fromJust (hashFromBytes (BS.replicate 28 0x5e))))
            otherName = AssetName (SBS.toShort "keepsake")
            assets = MultiAsset (Map.fromList [(policyIdOf r, Map.singleton (AssetName (SBS.toShort name)) 1), (other, Map.singleton otherName 1)])
            held = mkBasicTxOut walletAddress (MaryValue (Coin 20_000_000) assets) & datumTxOutL .~ mkInlineDatum (datumOf r from 12)
        plant (rgWorld r) (TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xb8))))) (TxIx 0)) held
        _ <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r name) >>= either (fail . show) pure
        unitsOnChain r name `shouldReturn` 0
        outputs <- Map.elems . chainOutputs <$> readIORef (worldChain (rgWorld r))
        let keepsakes = [out | out <- outputs, let MaryValue _ (MultiAsset held') = out ^. valueTxOutL, Map.member other held']
        length keepsakes `shouldBe` 1
        [out ^. datumTxOutL == NoDatum | out <- keepsakes] `shouldBe` [True]
    it "refuses a record that is not the registry's, as the mint does, before anything is built" $ do
        r <- registered
        sentBefore <- submissionsMade (rgWorld r)
        let record = rgRecord r
        wrong <- burnHeld (runtimeIn (rgWorld r)) (const (pure ())) (burnRequestOf r (BS.replicate 32 0x99)){burnRecord = record{attestationPolicy = BS.replicate 28 0x11}}
        wrong `shouldSatisfy` either (\case AttestationRefused (RecordOfAnotherPolicy _ _) -> True; _ -> False) (const False)
        submissionsMade (rgWorld r) `shouldReturn` sentBefore
  where
    -- how many units of the name the chain holds, over every output
    unitsOnChain r name = do
        outputs <- Map.elems . chainOutputs <$> readIORef (worldChain (rgWorld r))
        pure (sum [quantity | out <- outputs, (n, quantity) <- unitsOf (policyIdOf r) out, n == name])
    burnRequestOf r name =
        BurnRequest{burnBlueprint = worldBlueprint (rgWorld r), burnDeployment = rgDeployment r, burnRecord = rgRecord r, burnName = name, burnPayer = walletAddress}
    referenceOf r = case attestationReference (rgRecord r) of
        OutputReference tx ix -> TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes tx)))) (TxIx (fromInteger ix))
    walletAddressOf n = Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 n))))) StakeRefNull
