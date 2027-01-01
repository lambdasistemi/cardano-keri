{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAdvanceSpec
Description : the live checkpoint of an identifier is advanced by the rotation of its signed export the model admits, and refused by name otherwise

The rotation the command selects and checks is the model's (@Duplicity.rotationValid@, @signingValid@): bound to the
live checkpoint's actual predecessor, later in native sequence, its prior next threshold evaluated over the live
checkpoint's own commitments by the signers whose keys they name, its current threshold over its own keys. Two
layers, neither of which reads an expectation from the code that advances: the planner over a live checkpoint made
with the library's own datum builder, and the command over a deployed registry on a chain that keeps its unspent
outputs. The events are signed by seeds the test holds ("KelFixtures"), so a partial reveal, a later sequence and
the rotation of a rotation can be written; the matched keripy export and its negative are kept beside them.
-}
module Cardano.KERI.Deployment.RegistryAdvanceSpec (
    spec,
    boundSpec,
    attestedWorld,
    aid,
    base,
    rotates,
    interacts,
    judgedMove,
    attestedPolicyIds,
    moveTransaction,
    liveOfStream,
    outputWith,
    spentRef,
    successorOf,
    requestOf,
    rotationOver,
    writtenBy,
) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.Datum (
    CheckpointDatum (..),
    CheckpointDatumV2 (..),
    KeyMaterial (..),
    KeyStateView (..),
    checkpointDatumFromData,
    checkpointDatumToData,
    keyStateInceptionWellFormed,
    liveOfInception,
 )
import Cardano.KERI.AID.Checkpoint.Deposit (BondOption (..))
import Cardano.KERI.AID.Checkpoint.Registration (EventType (..), validateInceptionDatum)
import Cardano.KERI.AID.Checkpoint.Suspension (RecordedDatum (..), SuspensionClaim (..), recordedDatumToData)
import Cardano.KERI.AID.Checkpoint.Threshold (Threshold (..), Weight (..), evaluate, parseThresholdSpelling, spans)
import Cardano.KERI.AID.Ed25519 (verifyEd25519)
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.KEL (
    InceptionExport (..),
    RotationExport (..),
    RotationRefusal (..),
    StreamEvent (..),
    inceptionFromEvent,
    parseInceptionExport,
    parseRotationExport,
    streamEvents,
    streamReceipts,
    streamSignatures,
    thresholdFromSpelling,
 )
import Cardano.KERI.Deployment.KelFixtures
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), acceptedAt, accepts, purposeOf, refusedAt)
import Cardano.KERI.Deployment.LedgerEvaluation qualified as Evaluation
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Advance
import Cardano.KERI.Deployment.Registry.Chain (Refusal (..), RegistryRuntime (..), SubmitError (..), ValidityEnd (..), deriveRecordedDeployment, txInOfReference)
import Cardano.KERI.Deployment.Registry.Command.Advance (renderAdvanceFailure)
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Deploy (Deployed (..))
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..))
import Cardano.KERI.Deployment.Registry.Register (Registered (..), registerRegistration)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (AttestedReferences (..), CheckpointMove (..), advanceAttested)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), activeTokenName, scriptOfProgram)
import Cardano.KERI.Deployment.RegistryBookingChain
import Cardano.KERI.Deployment.RegistryDeploySpec (Chain (..), noFaults, walletAddress)
import Cardano.KERI.Deployment.RegistrySingularFold (foldedOrFail)
import Cardano.KERI.Deployment.RegistryTestSupport (namesNothingOfTheProgram)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built, txIn, walletOf)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..))
import Cardano.KERI.Deployment.TransactionRuntime (TransactionRuntime (..))
import Cardano.KERI.Deployment.WrongCommitmentRotation (controllerPublics, witnessPublics, witnessSeeds, wrongCommitmentRotation)
import Cardano.Ledger.Api.PParams (PParams)
import Cardano.Ledger.Api.Tx (bodyTxL, txIdTx)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Control.Monad (forM_, void)
import Data.Aeson qualified as Aeson
import Data.Aeson.KeyMap qualified as KM
import Data.ByteArray.Encoding (Base (Base16, Base64URLUnpadded), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Short qualified as SBS
import Data.Either (isRight)
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.IntSet qualified as IntSet
import Data.List (isInfixOf)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, isJust, listToMaybe)
import Data.Maybe.Strict (StrictMaybe (SJust))
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import KERI.CESR (Primitive (..), parsePrimitive)
import Lens.Micro ((&), (.~), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The identifier these examples advance: keys, commitments and witnesses the test holds
-- ---------------------------------------------------------------------------

-- | The inception: five keys, two to sign; five commitments, two to reveal; three witnesses, two to receipt.
base :: Made
base =
    inception
        Inception
            { icpKeys = [0x10 .. 0x14]
            , icpThreshold = Count 2
            , icpNext = [0x20 .. 0x24]
            , icpNextThreshold = Count 2
            , icpWitnesses = witnesses
            , icpToad = 2
            , icpTraits = []
            }

witnesses :: [Word8]
witnesses = [0x70, 0x71, 0x72]

aid :: Text
aid = TE.decodeUtf8 (madeAid base)

{- | A rotation after an event: the keys it reveals (all of them sign unless stated), the commitments it makes,
the witnesses unchanged.
-}
rotates :: Made -> Int -> [Word8] -> [Word8] -> [Word8] -> Made
rotates previous sn keys signers next = rotation (rotationOver previous sn keys signers next)

-- | The rotation 'rotates' writes, before it is signed and written in either form of the codes.
rotationOver :: Made -> Int -> [Word8] -> [Word8] -> [Word8] -> Rotation
rotationOver previous sn keys signers next =
    Rotation
        { rotAid = madeAid base
        , rotSn = sn
        , rotPrior = madeDigest previous
        , rotPriorNext = madeNext previous
        , rotKeys = keys
        , rotThreshold = Count (length keys)
        , rotNext = next
        , rotNextThreshold = Count 2
        , rotCuts = []
        , rotAdds = []
        , rotToad = 2
        , rotSigners = signers
        , rotWitnesses = witnesses
        }

interacts :: Made -> Int -> [Word8] -> Made
interacts previous sn keys =
    interaction Interaction{ixnAid = madeAid base, ixnSn = sn, ixnPrior = madeDigest previous, ixnNext = madeNext previous, ixnKeys = keys, ixnSigners = keys}

-- | The partial reveal: two of the five prior commitments, two of two current.
partial :: Made
partial = rotates base 1 [0x20, 0x23] [0x20, 0x23] [0x30 .. 0x34]

-- ---------------------------------------------------------------------------
-- The matched keripy export and its negative
-- ---------------------------------------------------------------------------

matched :: IO ByteString
matched = getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr" >>= BS.readFile

negative :: IO ByteString
negative = getDataFileName "deployment-test/fixtures/wrong-commitment-rotation.cesr" >>= BS.readFile

-- | The five current keys the matched rotation reveals, as the export spells them.
rotatedKeys :: [ByteString]
rotatedKeys =
    [ "DNmP1q8ECaTXNrE7ldaA-DSrwHo-s1ZIJDC_hXV7ecn1"
    , "DFpPnNjLK-_cwkKBy2dyXUhRa2DNfpZipSt1IkDoXt-A"
    , "DA0E6EZb0g-h2UJbmkxXT5cIgO3Y3jpbckSkLIkMM6hv"
    , "DMBICP_dL3dmqdPDNXGzhF-NYHzTtE74TeW7SQyaUuIr"
    , "DKEXJ9vhxB-1lqilkjq5LKD2pFN8ZA8ioRfV2Qwc8fF3"
    ]

-- ---------------------------------------------------------------------------
-- Live checkpoints and the events that wrote them
-- ---------------------------------------------------------------------------

-- | The live datum a folded registration of the inception at the head of a stream leaves.
liveOfStream :: ByteString -> IO CheckpointDatumV2
liveOfStream bytes = do
    inception' <- either fail pure (parseInceptionExport bytes)
    pure $ case liveOfInception (BS.replicate 29 0x11) 0 (inceptionDatum inception') (inceptionQualified inception') of
        live@CheckpointLive{} -> live
        terminated -> terminated

-- | The output of a live checkpoint: the active token of its identifier and the datum.
outputWith :: World -> CheckpointDatumV2 -> TxOut ConwayEra
outputWith world live =
    mkBasicTxOut
        (checkpointAddressOf world)
        (MaryValue (Coin 1_012_000_000) (MultiAsset (Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) 1))))
        & datumTxOutL .~ mkInlineDatum (checkpointDatumToData (V2 live))
  where
    registry = registryOf world
    policy = PolicyID (ScriptHash (fromJust (hashFromBytes (registryStatePolicy registry))))
    name = activeTokenName registry (lvAid live)

spentRef :: TxIn
spentRef = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0xc8))))) (TxIx 1)

plantLive :: World -> CheckpointDatumV2 -> IO TxIn
plantLive world live = do
    modifyIORef' (worldChain world) $ \chain -> chain{chainOutputs = Map.insert spentRef (outputWith world live) (chainOutputs chain)}
    pure spentRef

-- | The signed events that wrote a checkpoint, as the chain carries them: the exact bytes of each.
writtenBy :: [Made] -> [ByteString]
writtenBy = map madeEvent

-- | What the planner makes of an export over a live datum written by the events given.
planOver :: World -> CheckpointDatumV2 -> [ByteString] -> ByteString -> Either AdvanceRefusal (CheckpointMove, RotationExport)
planOver world live writer export = planAdvance export writer walletAddress (spentRef, outputWith world live)

-- | The live datum the move's successor is.
successorOf :: CheckpointMove -> IO CheckpointDatumV2
successorOf move = case checkpointDatumFromData (moveSuccessor move) of
    Just (V2 live@CheckpointLive{}) -> pure live
    other -> fail ("the successor is no live datum: " <> show other)

-- | The refusal of a planning, or nothing.
refusalOf :: Either AdvanceRefusal a -> Maybe RotationRefusal
refusalOf = \case
    Left (RotationRefused _ refusal) -> Just refusal
    _ -> Nothing

-- | A request whose writer evidence is the answer given.
requestOf :: World -> Either WriterMissing [ByteString] -> ByteString -> AdvanceRequest
requestOf world writer export =
    AdvanceRequest
        { advanceBlueprint = worldBlueprint world
        , advanceIdentity = deployedIdentity (worldDeployed world)
        , advanceRecord = deployedRecord (worldDeployed world)
        , advanceAid = aid
        , advanceExport = export
        , advanceWriter = \_ -> pure writer
        , advancePayer = walletAddress
        , advancePayee = Nothing
        }

atMay :: [a] -> Int -> Maybe a
atMay xs i = case drop i xs of
    (x : _) -> Just x
    [] -> Nothing

lastMay :: [a] -> Maybe a
lastMay xs = if null xs then Nothing else Just (last xs)

-- | A registry of the attested generation: the blueprint of the source build, with the fact and change policies.
attestedWorld :: IO World
attestedWorld = newAttestedWorld 1_000

-- | The raw payload a commitment spells.
rawCommitment :: Word8 -> ByteString
rawCommitment seed = case parsePrimitive (commitment seed) of
    Right (SelfAddressing raw, _) -> raw
    _ -> error "a commitment spells a digest"

-- | An identifier of the same keys and witnesses whose next rule is the one given.
withNextRule :: Rule -> Made
withNextRule rule' =
    inception
        Inception
            { icpKeys = [0x10 .. 0x14]
            , icpThreshold = Count 2
            , icpNext = [0x20 .. 0x24]
            , icpNextThreshold = rule'
            , icpWitnesses = witnesses
            , icpToad = 2
            , icpTraits = []
            }

-- | A rotation whose next keys and next rule are those given.
rotatesNext :: Made -> Made -> Int -> [Word8] -> [Word8] -> [Word8] -> Rule -> Made
rotatesNext identifier previous sn keys signers nextKeys nextRule =
    rotation
        Rotation
            { rotAid = madeAid identifier
            , rotSn = sn
            , rotPrior = madeDigest previous
            , rotPriorNext = madeNext previous
            , rotKeys = keys
            , rotThreshold = Count 2
            , rotNext = nextKeys
            , rotNextThreshold = nextRule
            , rotCuts = []
            , rotAdds = []
            , rotToad = 2
            , rotSigners = signers
            , rotWitnesses = witnesses
            }

-- | A rotation of another identifier than 'base', after the event given, revealing keys signed as stated.
rotatesOf :: Made -> Made -> Int -> [Word8] -> [Word8] -> Rule -> Made
rotatesOf identifier previous sn keys signers threshold =
    rotation
        Rotation
            { rotAid = madeAid identifier
            , rotSn = sn
            , rotPrior = madeDigest previous
            , rotPriorNext = madeNext previous
            , rotKeys = keys
            , rotThreshold = threshold
            , rotNext = [0x30 .. 0x34]
            , rotNextThreshold = Count 2
            , rotCuts = []
            , rotAdds = []
            , rotToad = 2
            , rotSigners = signers
            , rotWitnesses = witnesses
            }

spec :: Spec
spec = describe "#602 the live checkpoint is advanced by the rotation of its signed export, over the events that wrote it" $ do
    describe "#917 a rotation's signatures carry the codes of the lists they stand in" $ do
        let three = rotationOver base 1 [0x20, 0x21, 0x55] [0x20, 0x21, 0x55] [0x30 .. 0x34]
            withoutNew = three{rotSigners = [0x20, 0x21]}
            forms = [("A and 2A, with B for the key the commitments do not name", rotation), ("the big codes: 2A and 2B", rotationBig)]
        forM_ forms $ \(name, written) -> do
            it ("counts a signature of the current list alone toward the rotation's own threshold: " <> name) $ do
                world <- attestedWorld
                live <- liveOfStream (stream [base])
                (move, _) <- either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, written three]))
                successor <- successorOf move
                length (kmCurKeys (lvKeys successor)) `shouldBe` 3
            it ("needs it: without the new key's signature the three keys do not meet the rotation's threshold of three, " <> name) $ do
                world <- attestedWorld
                live <- liveOfStream (stream [base])
                refusalOf (planOver world live (writtenBy [base]) (stream [base, written withoutNew])) `shouldBe` Just CurrentQuorumUnsatisfied
        it "does not count a signature of the current list alone toward the prior next threshold, whatever key it is of" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            -- the partial reveal signs both keys with a code of both lists; the second written as the current list alone leaves one signer
            let reveal = rotationOver base 1 [0x20, 0x23] [0x20, 0x23] [0x30 .. 0x34]
                currentOnly big = rotationCurrentOnly big [0x23] reveal
            void (either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, partial])))
            refusalOf (planOver world live (writtenBy [base]) (stream [base, currentOnly False])) `shouldBe` Just PriorQuorumUnsatisfied
            refusalOf (planOver world live (writtenBy [base]) (stream [base, currentOnly True])) `shouldBe` Just PriorQuorumUnsatisfied
    describe "an export whose opening spells its sequence number as a JSON number (A-011): the planning of the command reads the headers" $
        mapM_
            ( \(name, what) ->
                it (name <> ": " <> what <> ", planned over the opening that wrote the checkpoint") $ do
                    exported <- getDataFileName ("deployment-test/fixtures/spelling-export-" <> name <> ".cesr") >>= BS.readFile
                    world <- attestedWorld
                    live <- liveOfStream exported
                    events <- either fail pure (streamEvents exported)
                    opening <- case events of
                        first : _ -> pure (streamRaw first)
                        [] -> fail "the export holds no event"
                    case planOver world live [opening] exported of
                        Right (_, planned) -> cdNativeSn (rotationDatum planned) `shouldBe` 1
                        Left refusal -> expectationFailure ("the rotation was refused: " <> show refusal)
            )
            [ ("r33", "a numeric opening and a rotation that spells its sequence as a string")
            , ("r34", "a numeric opening and a rotation that spells its sequence as a number too")
            ]
    describe "the export of the wrong commitment (the matched keripy export, other keys revealed)" $ do
        it "is the committed fixture exactly as the generator makes it from the matched export" $ do
            stream' <- matched
            made <- either fail pure (wrongCommitmentRotation stream')
            committed <- negative
            made `shouldBe` committed
        it "is signed by its five keys and receipted by its three witnesses over the exact event bytes: only the commitment fails" $ do
            world <- attestedWorld
            exported <- negative
            live <- liveOfStream exported
            events <- either fail pure (streamEvents exported)
            opening <- maybe (fail "no inception") pure (listToMaybe events)
            refusalOf (planOver world live [streamRaw opening] exported) `shouldBe` Just (PriorNextIndexRefused 1 0 0)
            rotationEvent <- maybe (fail "no rotation") pure (lastMay events)
            IntSet.fromList [i | (i, sig) <- streamSignatures rotationEvent, Just key <- [atMay controllerPublics i], verifyEd25519 key (streamRaw rotationEvent) sig]
                `shouldBe` IntSet.fromList [0 .. 4]
            IntSet.fromList [i | (i, sig) <- streamReceipts rotationEvent, Just witness <- [atMay witnessPublics i], verifyEd25519 witness (streamRaw rotationEvent) sig]
                `shouldBe` IntSet.fromList [0 .. length witnessSeeds - 1]
    describe "the planner over a live checkpoint and the events that wrote it" $ do
        it "spells the successor of the matched rotation: the signed identifier, sequence one, the five revealed keys in order" $ do
            world <- attestedWorld
            exported <- matched
            live <- liveOfStream exported
            events <- either fail pure (streamEvents exported)
            (move, _) <- either (fail . show) pure (planOver world live (map streamRaw (take 1 events)) exported)
            successor <- successorOf move
            lvAid successor `shouldBe` "EDujsIfURabzXyyBulukdlPkG_BX9d4px6VEQFMd33zT"
            (lvSn successor, lvEpoch successor, lvPoisoned successor) `shouldBe` (1, 1, False)
            kmCurKeys (lvKeys successor) `shouldBe` rotatedKeys
        it "admits the partial reveal: two of the five prior commitments, two of two current" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            (move, rotation') <- either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, partial]))
            successor <- successorOf move
            kmCurKeys (lvKeys successor) `shouldBe` map (keyText 68) [0x20, 0x23]
            lvSn successor `shouldBe` 1
            kmCurThreshold (lvKeys successor) `shouldBe` cdCurThreshold (rotationDatum rotation')
            kmNextKeys (lvKeys successor) `shouldBe` map rawCommitment [0x30 .. 0x34]
        it "admits the rotation of native sequence 3 that names the interaction of sequence 2 as its prior event, over the settled successor (receipt 8)" $ do
            world <- attestedWorld
            let gap = interacts partial 2 [0x20, 0x23]
                later = rotates gap 3 [0x30, 0x34] [0x30, 0x34] [0x40 .. 0x44]
                exported = stream [base, partial, gap, later]
            settled <- do
                atInception <- liveOfStream (stream [base])
                (first', _) <- either (fail . show) pure (planOver world atInception (writtenBy [base]) exported)
                successorOf first'
            lvSn settled `shouldBe` 1
            (again, _) <- either (fail . show) pure (planOver world settled (writtenBy [base, partial]) exported)
            final <- successorOf again
            (lvSn final, lvEpoch final, kmCurKeys (lvKeys final)) `shouldBe` (3, 2, map (keyText 68) [0x30, 0x34])
        it "admits a gap in the native sequence: the rotation is later, not the next" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            (move, _) <- either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, rotates base 5 [0x20, 0x21] [0x20, 0x21] [0x30 .. 0x34]]))
            successor <- successorOf move
            lvSn successor `shouldBe` 5
        it "compares nothing of the prior-event field: a rotation that names no event of the export is admitted as the chain admits it" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            let strangerPrior = rotation (stranger{rotPrior = "EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"})
                stranger = Rotation{rotAid = madeAid base, rotSn = 1, rotPrior = madeDigest base, rotPriorNext = madeNext base, rotKeys = [0x20, 0x21], rotThreshold = Count 2, rotNext = [0x30 .. 0x34], rotNextThreshold = Count 2, rotCuts = [], rotAdds = [], rotToad = 2, rotSigners = [0x20, 0x21], rotWitnesses = witnesses}
            void (either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, strangerPrior])))
        it "refuses a rotation whose keys do not match the next-key commitments: one key the checkpoint commits to and one it does not" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotates base 1 [0x20, 0x55] [0x20, 0x55] [0x30 .. 0x34]])) `shouldBe` Just PriorQuorumUnsatisfied
        it "refuses keys the checkpoint commits to, signed by too few of its own current threshold" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotates base 1 [0x20, 0x21, 0x22] [0x20, 0x21] [0x30 .. 0x34]])) `shouldBe` Just CurrentQuorumUnsatisfied
        it "refuses an export with no rotation later than the checkpoint, however the sequence of the rotation it holds" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotates base 0 [0x20, 0x21] [0x20, 0x21] [0x30 .. 0x34]])) `shouldBe` Just (NoLaterRotation 0)
            refusalOf (planOver world live (writtenBy [base]) (stream [base])) `shouldBe` Just (NoLaterRotation 0)
        it "refuses to plan the earlier refutation of a claim by a rotation at the checkpoint's own sequence number, as it refuses an advance" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            let claim =
                    SuspensionClaim
                        { scSuspender = BS.replicate 29 0x61
                        , scSn = 2
                        , scDigest = BS.replicate 32 0x62
                        , scOpenedAt = 1
                        , scStake = 22_000_000
                        }
                claimedOutput = outputWith world live & datumTxOutL .~ mkInlineDatum (recordedDatumToData (CheckpointClaimedDatum live claim))
                plannedOver export = planAdvance export (writtenBy [base]) walletAddress (spentRef, claimedOutput)
            refusalOf (plannedOver (stream [base, rotates base 0 [0x20, 0x21] [0x20, 0x21] [0x30 .. 0x34]])) `shouldBe` Just (NoLaterRotation 0)
            refusalOf (plannedOver (stream [base])) `shouldBe` Just (NoLaterRotation 0)
        it "refuses an export of another identifier and an output that holds no live datum" $ do
            world <- attestedWorld
            exported <- matched
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) exported) `shouldBe` Just RotationOfAnotherIdentifier
            let bare = (spentRef, mkBasicTxOut (checkpointAddressOf world) (MaryValue (Coin 1_012_000_000) mempty))
            void (planAdvance (stream [base, partial]) (writtenBy [base]) walletAddress bare) `shouldBe` Left (CheckpointNotLive spentRef)
    describe "the events that wrote the checkpoint must project to it, its epoch included" $ do
        it "refuses writer events of another key state than the live checkpoint's" $ do
            world <- attestedWorld
            let other = rotates base 1 [0x21, 0x22] [0x21, 0x22] [0x50 .. 0x54]
                exported = stream [base, other, rotates other 2 [0x50, 0x51] [0x50, 0x51] [0x60 .. 0x64]]
            atInception <- liveOfStream (stream [base])
            (first', _) <- either (fail . show) pure (planOver world atInception (writtenBy [base]) (stream [base, partial]))
            settled <- successorOf first'
            refusalOf (planOver world settled (writtenBy [base, other]) exported) `shouldBe` Just (WriterDoesNotProject 1)
        it "refuses writer events of the same key state and sequence reached by another establishment depth (the epoch is not replaced)" $ do
            world <- attestedWorld
            atInception <- liveOfStream (stream [base])
            -- one rotation to sequence 2 reaches epoch 1; two reach epoch 2 with the same projected key state
            let direct = rotates base 2 [0x20, 0x23] [0x20, 0x23] [0x40 .. 0x44]
                stepping = rotates base 1 [0x21, 0x22] [0x21, 0x22] [0x20 .. 0x24]
                steppedTo = rotates stepping 2 [0x20, 0x23] [0x20, 0x23] [0x40 .. 0x44]
                further = rotates direct 3 [0x40, 0x41] [0x40, 0x41] [0x50 .. 0x54]
            (move, _) <- either (fail . show) pure (planOver world atInception (writtenBy [base]) (stream [base, direct]))
            live <- successorOf move
            (lvSn live, lvEpoch live) `shouldBe` (2, 1)
            -- the writer the live checkpoint has is the direct rotation: it projects, and the next rotation is admitted
            void (either (fail . show) pure (planOver world live (writtenBy [base, direct]) (stream [base, direct, further])))
            -- writer events that reach the same state in two rotations do not project to epoch 1
            refusalOf (planOver world live (writtenBy [base, stepping, steppedTo]) (stream [base, stepping, steppedTo, further]))
                `shouldBe` Just (WriterDoesNotProject 2)
        it "reads no writer evidence it cannot read: no event, an event of another type" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live [] (stream [base, partial])) `shouldSatisfy` isWriterUnreadable
            refusalOf (planOver world live [madeEvent (interacts base 1 [0x10 .. 0x14])] (stream [base, partial])) `shouldSatisfy` isWriterUnreadable
    describe "every event is identified by the digest of its own signed bytes, recomputed" $ do
        it "refuses an offered rotation that is an event already installed, naming it, whatever its prior field" $ do
            world <- attestedWorld
            atInception <- liveOfStream (stream [base])
            (first', _) <- either (fail . show) pure (planOver world atInception (writtenBy [base]) (stream [base, partial]))
            settled <- successorOf first'
            refusalOf (planOver world settled (writtenBy [base, partial]) (stream [base, partial]))
                `shouldBe` Just (AlreadyInstalled (rawDigestOf partial) 1)
        it "refuses a replayed export of the live writer when the writer is the inception: the export ends at the installed event" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base])) `shouldBe` Just (NoLaterRotation 0)
        it "refuses an older installed rotation offered again while a newer writer is live, naming that rotation" $ do
            world <- attestedWorld
            let second = rotates partial 2 [0x30, 0x34] [0x30, 0x34] [0x40 .. 0x44]
            atInception <- liveOfStream (stream [base])
            (first', _) <- either (fail . show) pure (planOver world atInception (writtenBy [base]) (stream [base, partial]))
            settled <- successorOf first'
            (again, _) <- either (fail . show) pure (planOver world settled (writtenBy [base, partial]) (stream [base, partial, second]))
            live <- successorOf again
            refusalOf (planOver world live (writtenBy [base, partial, second]) (stream [base, partial]))
                `shouldBe` Just (AlreadyInstalled (rawDigestOf partial) 1)
            refusalOf (planOver world live (writtenBy [base, partial, second]) (stream [base, partial, second]))
                `shouldBe` Just (AlreadyInstalled (rawDigestOf second) 2)
        it "requires the offered rotation's own digest to compute and to be the digest of its exact bytes" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            let tampered = BS.concat [fst (BS.breakSubstring (madeDigest partial) (madeMessage partial)), madeDigest base, BS.drop (BS.length (madeDigest partial)) (snd (BS.breakSubstring (madeDigest partial) (madeMessage partial)))]
            refusalOf (planOver world live (writtenBy [base]) (stream [base] <> tampered))
                `shouldSatisfy` \case
                    Just (RotationMalformed why) -> "digest" `isInfixOf` why
                    _ -> False
        it "names the live checkpoint when the validity window leaves no slot, before it builds" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            submitted <- submissionsMade world
            let runtime = (runtimeOf noFaults world){rtValidityEnd = pure NoUsableWindow}
            outcome <- advanceRegistration runtime (\_ -> pure ()) (requestOf world (Right (writtenBy [base])) (stream [base, partial]))
            outcome `shouldBe` Left (AdvanceRefused (NoValidityWindow planted))
            submissionsMade world `shouldReturn` submitted
        it "advances a reachable protected successor with only current receipts" $ do
            world <- newJointWorld 1 1_000
            let runtime = runtimeOf noFaults world
                current keys receivers =
                    rotation
                        Rotation
                            { rotAid = madeAid base
                            , rotSn = 2
                            , rotPrior = madeDigest partial
                            , rotPriorNext = madeNext partial
                            , rotKeys = [0x30, 0x31]
                            , rotSigners = keys
                            , rotNext = [0x40, 0x41]
                            , rotThreshold = Count 2
                            , rotNextThreshold = Count 2
                            , rotCuts = []
                            , rotAdds = []
                            , rotToad = 2
                            , rotWitnesses = receivers
                            }
                submit writer bytes = advanceRegistration runtime (const (pure ())) (requestOf world (Right (writtenBy writer)) bytes)
            opening <- either fail pure (parseInceptionExport (stream [base]))
            booked <- registerRegistration runtime (const (pure ())) (registerRequestOf world opening) >>= either (fail . show) pure
            _ <- foldedOrFail world (registeredOutput booked)
            firstAdvance <- submit [base] (stream [base, partial]) >>= either (fail . show) pure
            beforeCount <- submissionsMade world
            let attempt keys receipts = submit [base, partial] (stream [current keys receipts])
            forM_ [([0x30], witnesses), ([0x30, 0x31], take 2 witnesses), ([0x30, 0x31], take 1 witnesses)] $ \(keys, receipts) -> do
                refused <- attempt keys receipts
                case refused of
                    Left (AdvanceRefused (RotationRefused ref _)) -> ref `shouldBe` advancedSuccessor firstAdvance
                    other -> expectationFailure (show other)
            submissionsMade world `shouldReturn` beforeCount
            next <- attempt [0x30, 0x31] witnesses >>= either (fail . show) pure
            advancedSpent next `shouldBe` advancedSuccessor firstAdvance
        it "refuses a live rotation when the predecessor quorum exceeds its roster" $ do
            world <- newJointWorld 3 1_000
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            submitted <- submissionsMade world
            outcome <- advanceRegistration (runtimeOf noFaults world) (const (pure ())) (requestOf world (Right (writtenBy [base])) (stream [base, partial]))
            case outcome of
                Left (AdvanceRefused (RotationRefused ref _)) -> ref `shouldBe` planted
                other -> expectationFailure ("expected refusal by the joint rotation verifier, received " <> show other)
            submissionsMade world `shouldReturn` submitted
        it "refuses a rotation of the writer events that names another identifier than the checkpoint's" $ do
            world <- attestedWorld
            let stranger =
                    inception
                        Inception
                            { icpKeys = [0x80 .. 0x84]
                            , icpThreshold = Count 2
                            , icpNext = [0x20 .. 0x24]
                            , icpNextThreshold = Count 2
                            , icpWitnesses = witnesses
                            , icpToad = 2
                            , icpTraits = []
                            }
                strangerRotation = rotatesOf stranger stranger 1 [0x20, 0x21] [0x20, 0x21] (Count 2)
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base] <> [madeEvent strangerRotation]) (stream [base, partial]))
                `shouldBe` Just WriterOfAnotherIdentifier
        it "names the checkpoint in a refusal, and says that nothing was submitted or spent" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Right (writtenBy [base])) (stream [base, rotates base 1 [0x20, 0x55] [0x20, 0x55] [0x30 .. 0x34]]))
            case outcome of
                Left failure@(AdvanceRefused refusal) -> do
                    renderAdvanceRefusal refusal `shouldSatisfy` isInfixOf (renderTxIn planted)
                    renderAdvanceFailure failure `shouldSatisfy` elem "nothing was submitted; nothing was spent"
                    namesNothingOfTheProgram (renderAdvanceFailure failure)
                other -> expectationFailure ("a refusal was expected: " <> show other)
        it "words a stopped advance for the provider, leaving the provider's own words as they were and no mark in the report" $ do
            let theirs = "the node refused by the ledger"
                report failure = unlines (renderAdvanceFailure (AdvanceTransaction failure))
                unmarked shown = filter (`elem` ("\xE000\xE001" :: String)) shown `shouldBe` ""
            report (NodeFailed theirs) `shouldSatisfy` isInfixOf ("the provider could not be read: node-failed: " <> theirs <> "\n")
            report (EvaluationFailed theirs) `shouldSatisfy` isInfixOf ("the local evaluation refused the advance: " <> theirs <> "\n")
            unmarked (report (NodeFailed theirs))
            unmarked (report (EvaluationFailed theirs))
        it "names every output it refuses over by its transaction and index, and says a deployment that disagrees in words" $ do
            world <- attestedWorld
            planted <- liveOfStream (stream [base]) >>= plantLive world
            let refusals =
                    [ CheckpointReferenceMissing planted
                    , CheckpointNotLive planted
                    , NoValidityWindow planted
                    , WriterEvidenceMissing planted (WriterEvidenceAbsent "no bytes")
                    , DeploymentRefused (ReferenceOutputsMissing [planted])
                    ]
                lined = concatMap (take 1 . renderAdvanceFailure . AdvanceRefused) refusals
            -- every refusal is asked before any is judged, so one run shows each that is wrong
            filter (not . isInfixOf (renderTxIn planted)) lined `shouldBe` []
            namesNothingOfTheProgram lined
    describe "the signing domain of the model: positive counts, weighted rules spanning the keys, positions in the predecessor's order" $ do
        it "refuses a rotation under a next rule of zero: the declaration is admitted at registration, and signs nothing" $ do
            world <- attestedWorld
            let zero = withNextRule (Count 0)
                exported = stream [zero, rotatesOf zero zero 1 [0x20, 0x21] [0x20, 0x21] (Count 2)]
            -- admitted: the inception reads, and the checkpoint it makes is live
            live <- liveOfStream exported
            -- the evaluation alone takes zero as met: the retained old behaviour
            evaluate (Unweighted 0) 5 IntSet.empty `shouldBe` True
            refusalOf (planOver world live (writtenBy [zero]) exported) `shouldBe` Just PriorQuorumUnsatisfied
        it "refuses a weighted next rule that spans fewer positions than there are commitments, which the evaluation alone meets" $ do
            world <- attestedWorld
            let short = withNextRule (Weights ["1/2", "1/2"])
                exported = stream [short, rotatesOf short short 1 [0x20, 0x21] [0x20, 0x21] (Count 2)]
            live <- liveOfStream exported
            evaluate (Weighted [[Weight 1 2, Weight 1 2]]) 5 (IntSet.fromList [0, 1]) `shouldBe` True
            refusalOf (planOver world live (writtenBy [short]) exported) `shouldBe` Just PriorQuorumUnsatisfied
        it "evaluates the weights at the predecessor's positions, not the positions of the keys the rotation reveals" $ do
            world <- attestedWorld
            let weighted = withNextRule (Weights ["1", "1/4", "1/4", "1/4", "1/4"])
            live <- liveOfStream (stream [weighted])
            -- the commitments at positions 3 and 4 weigh a quarter each: together half of what the rule asks
            refusalOf (planOver world live (writtenBy [weighted]) (stream [weighted, rotatesOf weighted weighted 1 [0x23, 0x24] [0x23, 0x24] (Count 2)]))
                `shouldBe` Just PriorQuorumUnsatisfied
            -- the weights read at the revealed keys' own positions (1 and 1/4) would have met it
            evaluate (Weighted [[Weight 1 1, Weight 1 4, Weight 1 4, Weight 1 4, Weight 1 4]]) 5 (IntSet.fromList [0, 1]) `shouldBe` True
            -- the commitment at position 0 weighs one, wherever the rotation lists its key
            (move, _) <- either (fail . show) pure (planOver world live (writtenBy [weighted]) (stream [weighted, rotatesOf weighted weighted 1 [0x24, 0x20] [0x24, 0x20] (Count 2)]))
            successor <- successorOf move
            kmCurKeys (lvKeys successor) `shouldBe` map (keyText 68) [0x24, 0x20]
        it "refuses a weighted current rule that does not span the rotation's keys" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotatesOf base base 1 [0x20, 0x21] [0x20, 0x21] (Weights ["1/2", "1/2", "1/2"])]))
                `shouldSatisfy` isJust
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotatesOf base base 1 [0x20, 0x21] [0x20, 0x21] (Count 0)]))
                `shouldSatisfy` isJust
    describe "a next rule with a group of keys: the group's outer weight counts once, when its members' weights reach one" $ do
        let grouped = withNextRule (Raw "[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/4\",\"1/4\",\"1/4\"]")
        it "accepts a rotation signed by both members of the group and the keys that complete the clause" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [grouped])
            let signedBy = [0x20, 0x21, 0x22, 0x23]
            refusalOf (planOver world live (writtenBy [grouped]) (stream [grouped, rotatesOf grouped grouped 1 signedBy signedBy (Count 2)]))
                `shouldBe` Nothing
        it "reads a signed spelling of a group the same way at both readers: the event reader and the registration builder's" $
            mapM_
                (\spelled -> thresholdFromSpelling spelled `shouldBe` parseThresholdSpelling spelled)
                ["[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/2\"]", "[\"1/2\",{\"1/2\":[\"1/2\",\"1/2\"]}]", "[[{\"1/2\":[\"1/3\",\"2/3\"]},\"1/2\"],[\"1\"]]", "[\"1/2\",\"1/4\",\"1/4\"]"]
        it "refuses the same rotation with one member of the group missing: the outer weight is not earned, the clause totals three quarters" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [grouped])
            let signedBy = [0x20, 0x22, 0x23, 0x24]
            refusalOf (planOver world live (writtenBy [grouped]) (stream [grouped, rotatesOf grouped grouped 1 signedBy signedBy (Count 2)]))
                `shouldBe` Just PriorQuorumUnsatisfied
    describe "a rotation with a group of keys, through the transaction builder and the attested policies" $ do
        let grouped = withNextRule (Raw "[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/4\",\"1/4\",\"1/4\"]")
            signedBy = [0x20, 0x21, 0x22, 0x23]
            groupedNow = Raw "[{\"1/2\":[\"1/2\",\"1/2\"]},\"1/4\",\"1/4\"]"
            moveOf world live written export = either (fail . show) (pure . fst) (planOver world live written export)
            -- the signatures of the evidence (field three), at the positions that remain
            signedAt keep move =
                move
                    { movePayload = case movePayload move of
                        PLC.Constr 0 [event, cuts, adds, PLC.List signatures, receipts] ->
                            PLC.Constr 0 [event, cuts, adds, PLC.List [s | s@(PLC.List (PLC.I position : _)) <- signatures, position `elem` keep], receipts]
                        other -> other
                    }
        it "builds and has the ledger accept the rotation signed by both members of the group and the keys that complete the clause" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [grouped])
            move <- moveOf world live (writtenBy [grouped]) (stream [grouped, rotatesOf grouped grouped 1 signedBy signedBy (Count 2)])
            (_, answers, _, _) <- judgedMove world move
            accepts answers `shouldBe` True
        it "builds and has the ledger accept the rotation whose own current rule has a group" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [grouped])
            move <- moveOf world live (writtenBy [grouped]) (stream [grouped, rotatesOf grouped grouped 1 [0x20, 0x21, 0x22, 0x23] signedBy groupedNow])
            (_, answers, _, _) <- judgedMove world move
            accepts answers `shouldBe` True
        it "has the fact policy refuse the same evidence with one member of the group's signature removed: the outer weight is not earned" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [grouped])
            move <- moveOf world live (writtenBy [grouped]) (stream [grouped, rotatesOf grouped grouped 1 signedBy signedBy (Count 2)])
            (tx, answers, factPolicy, _) <- judgedMove world (signedAt [0, 2, 3] move)
            accepts answers `shouldBe` False
            refusedAt tx answers (Minting factPolicy) `shouldBe` True
    describe "a declared group that cannot earn" $ do
        let below = "[\"1\",{\"1/2\":[\"1/3\",\"1/3\"]}]" -- keripy's control "D next inner below one"
            admitted = "[\"1/2\",{\"1/2\":[\"1/2\",\"1/2\"]}]" -- keripy's admitted nested declaration
            rotatesDeclaring nextKeys nextRule =
                rotatesNext base base 1 [0x20, 0x21] [0x20, 0x21] nextKeys (Raw nextRule)
            malformedAs why = \case
                Just (RotationMalformed message) -> why `isInfixOf` message
                _ -> False
        it "refuses a rotation whose next rule has a group below one although a flat weight reaches the clause" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotatesDeclaring [0x30, 0x31, 0x32] below]))
                `shouldSatisfy` malformedAs "UnsatisfiableGroup"
        it "refuses a rotation whose next rule has an empty group" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotatesDeclaring [0x30] "[\"1\",{\"1/2\":[]}]"]))
                `shouldSatisfy` malformedAs "EmptyGroup"
        it "accepts the same rotation under the adjacent valid nested declaration" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            refusalOf (planOver world live (writtenBy [base]) (stream [base, rotatesDeclaring [0x30, 0x31, 0x32] admitted]))
                `shouldBe` Nothing
        it "refuses the inception that declares a group below one, at the builder's inception predicate, and admits the adjacent valid one" $ do
            let declared nextRule = either fail pure (parseInceptionExport (stream [withNextRule (Raw nextRule)]))
            refused <- declared below
            validateInceptionDatum Icp (inceptionDatum refused) `shouldSatisfy` either (isInfixOf "UnsatisfiableGroup" . show) (const False)
            keyStateInceptionWellFormed (inceptionDatum refused) `shouldSatisfy` either (isInfixOf "UnsatisfiableGroup" . show) (const False)
            valid <- declared admitted
            validateInceptionDatum Icp (inceptionDatum valid) `shouldBe` Right ()
    describe "the rotation width of the keripy fixtures W00 to W03" $ do
        let fixtureCase label = do
                path <- getDataFileName "test/keri-fixtures/fixtures/rotation-width.json"
                top <- Aeson.eitherDecodeFileStrict path >>= either fail pure
                let found =
                        [ c
                        | Aeson.Object top' <- [top]
                        , Just (Aeson.Array cases) <- [KM.lookup "cases" top']
                        , Aeson.Object c <- toList cases
                        , Just (Aeson.String l) <- [KM.lookup "id" c]
                        , l == label
                        ]
                case found of
                    [c] -> pure c
                    _ -> fail ("the case " <> T.unpack label <> " is not in the fixture exactly once")
            hexField c name = case KM.lookup name c of
                Just (Aeson.String t) -> either fail pure (convertFromBase Base16 (TE.encodeUtf8 t))
                other -> fail ("no hex field " <> show name <> ": " <> show other)
            signaturesOf c = case KM.lookup "ctrl_sigs" c of
                Just (Aeson.Array sigs) ->
                    sequence
                        [ (,) (fromIntegral (index :: Integer)) <$> either fail pure (convertFromBase Base16 (TE.encodeUtf8 sig))
                        | Aeson.Array pair <- toList sigs
                        , [Aeson.Number n, Aeson.String sig] <- [toList pair]
                        , let index = round n
                        ]
                other -> fail ("no signatures: " <> show other)
            digitOf n = (['A' .. 'Z'] <> ['a' .. 'z'] <> ['0' .. '9'] <> "-_") !! n
            counterOf code n = code <> B8.pack [digitOf (n `div` 64), digitOf (n `mod` 64)]
            indexedOf (index, sig) = B8.pack ['A', digitOf index] <> BS.drop 2 (convertToBase Base64URLUnpadded (BS.pack [0, 0] <> sig))
            signedMessage raw sigs =
                let body = counterOf "-A" (length sigs) <> BS.concat (map indexedOf sigs)
                 in raw <> counterOf "-V" (BS.length body `div` 4) <> body
            -- the fixture's inception is the written event; its rotation is the signed export's second message
            planned label = do
                c <- fixtureCase label
                inceptionRaw <- hexField c "inception_hex"
                rotationRaw <- hexField c "rotation_hex"
                sigs <- signaturesOf c
                incepted <- either fail pure (inceptionFromEvent inceptionRaw [] [])
                let live = case liveOfInception (BS.replicate 29 0x11) 0 (inceptionDatum incepted) (inceptionQualified incepted) of
                        l@CheckpointLive{} -> l
                        other -> error ("not live: " <> show other)
                world <- attestedWorld
                pure (refusalOf (planOver world live [inceptionRaw] (inceptionRaw <> counterOf "-V" 0 <> signedMessage rotationRaw sigs)))
            malformedAs why = \case
                Just (RotationMalformed message) -> why `isInfixOf` message
                _ -> False
        it "W00: two commitments and two weights, equal width, is accepted (the control)" $
            planned "W00" >>= (`shouldBe` Nothing)
        it "W01: three commitments and a declaration of two weights (1/2, 1/2) is accepted" $
            planned "W01" >>= (`shouldBe` Nothing)
        it "W02: three commitments and a declaration of one weight (1) is accepted" $
            planned "W02" >>= (`shouldBe` Nothing)
        it "W03: two commitments and a declaration of three weights is refused as wider than the commitments" $
            planned "W03" >>= (`shouldSatisfy` malformedAs "PartitionMismatch")
        it "a narrow declaration signs nothing later: its rule spans fewer positions than its commitments" $ do
            spans (Weighted [[Weight 1 2, Weight 1 2]]) 3 `shouldBe` False
            spans (Weighted [[Weight 1 1]]) 3 `shouldBe` False
            spans (Weighted [[Weight 1 2, Weight 1 2]]) 2 `shouldBe` True
    describe "the local Advance and Freeze export checks the prior next rule as the model does" $ do
        let incepting nextKeys nextRule =
                inception
                    Inception
                        { icpKeys = [0x10, 0x11]
                        , icpThreshold = Count 2
                        , icpNext = nextKeys
                        , icpNextThreshold = nextRule
                        , icpWitnesses = []
                        , icpToad = 0
                        , icpTraits = []
                        }
            exportOf nextKeys nextRule signers =
                let first' = incepting nextKeys nextRule
                    second' =
                        rotation
                            Rotation
                                { rotAid = madeAid first'
                                , rotSn = 1
                                , rotPrior = madeDigest first'
                                , rotPriorNext = madeNext first'
                                , rotKeys = nextKeys
                                , rotThreshold = Count 2
                                , rotNext = [0x30, 0x31]
                                , rotNextThreshold = Count 1
                                , rotCuts = []
                                , rotAdds = []
                                , rotToad = 0
                                , rotSigners = signers
                                , rotWitnesses = []
                                }
                 in parseRotationExport (stream [first', second'])
            refused = either (const True) (const False)
        it "accepts the committed rule the signers meet (the controls: a count and a weighted rule spanning the commitments)" $ do
            exportOf [0x20, 0x21, 0x22] (Count 2) [0x20, 0x21] `shouldSatisfy` isRight
            exportOf [0x20, 0x21, 0x22] (Weights ["1/2", "1/4", "1/4"]) [0x20, 0x21, 0x22] `shouldSatisfy` isRight
        it "refuses a prior numeric zero over three commitments, which the evaluation alone meets" $
            exportOf [0x20, 0x21, 0x22] (Count 0) [0x20, 0x21] `shouldSatisfy` refused
        it "refuses a prior weighted rule over two of three commitments, whose covered positions the signers satisfy" $ do
            evaluate (Weighted [[Weight 1 2, Weight 1 2]]) 3 (IntSet.fromList [0, 1]) `shouldBe` True
            exportOf [0x20, 0x21, 0x22] (Weights ["1/2", "1/2"]) [0x20, 0x21] `shouldSatisfy` refused
        it "refuses the rule the signers do not meet (a count of three, two signing)" $
            exportOf [0x20, 0x21, 0x22] (Count 3) [0x20, 0x21] `shouldSatisfy` refused
    describe "the command over a deployed registry, and the evidence the chain must show" $ do
        it "refuses, before it builds or pays, when the provider shows no transaction that produced the checkpoint" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            submitted <- submissionsMade world
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Left (NoProducingTransaction "no history")) (stream [base, partial]))
            outcome `shouldBe` Left (AdvanceRefused (WriterEvidenceMissing planted (NoProducingTransaction "no history")))
            submissionsMade world `shouldReturn` submitted
            chain <- readIORef (worldChain world)
            Map.member planted (chainOutputs chain) `shouldBe` True
        it "refuses, with the same stand, when the producing transaction does not carry the bytes of the event" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            submitted <- submissionsMade world
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Left (WriterEvidenceAbsent "no bytes")) (stream [base, partial]))
            outcome `shouldBe` Left (AdvanceRefused (WriterEvidenceMissing planted (WriterEvidenceAbsent "no bytes")))
            submissionsMade world `shouldReturn` submitted
        it "refuses a writer that does not project to the checkpoint, before it builds" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            _ <- plantLive world live
            submitted <- submissionsMade world
            let other = inception Inception{icpKeys = [0x80 .. 0x84], icpThreshold = Count 2, icpNext = [0x20 .. 0x24], icpNextThreshold = Count 2, icpWitnesses = witnesses, icpToad = 2, icpTraits = []}
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Right (writtenBy [other])) (stream [base, partial]))
            outcome `shouldBe` Left (AdvanceRefused (RotationRefused spentRef (WriterDoesNotProject 0)))
            submissionsMade world `shouldReturn` submitted
        it "refuses a rotation whose keys do not match the commitments on the live checkpoint: nothing is submitted and the output stays" $ do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            planted <- plantLive world live
            submitted <- submissionsMade world
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Right (writtenBy [base])) (stream [base, rotates base 1 [0x20, 0x55] [0x20, 0x55] [0x30 .. 0x34]]))
            outcome `shouldBe` Left (AdvanceRefused (RotationRefused spentRef PriorQuorumUnsatisfied))
            submissionsMade world `shouldReturn` submitted
            chain <- readIORef (worldChain world)
            Map.member planted (chainOutputs chain) `shouldBe` True
        it "refuses when the chain holds no live checkpoint of the identifier, before it pays" $ do
            world <- attestedWorld
            submitted <- submissionsMade world
            outcome <- advanceRegistration (runtimeOf noFaults world) (\_ -> pure ()) (requestOf world (Right (writtenBy [base])) (stream [base, partial]))
            outcome `shouldBe` Left (AdvanceRefused (NoLiveCheckpoint aid))
            submissionsMade world `shouldReturn` submitted
        describe "the advance the command submits to its runtime, evaluated by the ledger" $ do
            let requiredPurposes sub = do
                    (fact, change) <- attestedPolicyIds (subWorld sub)
                    pure [SpendingOf (subPlanted sub), Minting fact, Minting change]
                evaluatedUnder utxo tx = do
                    params <- Evaluation.parameters
                    pure (Evaluation.evaluated params utxo tx)
                everyPurposeAccepted tx answers = all (acceptedAt tx answers)
            it "evaluates the protected spend and both mints of a joint-witness advance" $ do
                world <- newJointWorld 1 1_000
                sub <- advanceSubmittingOver world
                answers <- evaluatedUnder (subUtxo sub) (subTx sub)
                length answers `shouldBe` 3
                accepts answers `shouldBe` True
            it "advances the live checkpoint by the partial reveal: the ledger accepts the checkpoint spend and both mints of the transaction submitted, and its output at index zero is the successor" $ do
                sub <- advanceSubmitting
                purposes <- requiredPurposes sub
                answers <- evaluatedUnder (subUtxo sub) (subTx sub)
                -- the evaluated transaction is the one the command reports, and it spends the checkpoint planted
                txIdTx (subTx sub) `shouldBe` advancedTransaction (subAdvanced sub)
                Set.member (subPlanted sub) (subTx sub ^. bodyTxL . inputsTxBodyL) `shouldBe` True
                Map.member (subPlanted sub) (subUtxo sub) `shouldBe` True
                accepts answers `shouldBe` True
                everyPurposeAccepted (subTx sub) answers purposes `shouldBe` True
                -- the successor observed on the chain is output zero of that same transaction
                advancedSuccessor (subAdvanced sub) `shouldBe` TxIn (txIdTx (subTx sub)) (TxIx 0)
                let chain = subAfter sub
                Map.member (subPlanted sub) (chainOutputs chain) `shouldBe` False
                successor <- maybe (fail "the successor is not on the chain") pure (Map.lookup (advancedSuccessor (subAdvanced sub)) (chainOutputs chain))
                Just successor `shouldBe` listToMaybe (toList (subTx sub ^. bodyTxL . outputsTxBodyL))
                (inlineDatumOf successor >>= checkpointDatumFromData) `shouldBe` Just (V2 (subExpected sub))
                kmCurKeys (lvKeys (subExpected sub)) `shouldBe` map (keyText 68) [0x20, 0x23]
                let tokensOf out = case out ^. valueTxOutL of MaryValue _ assets -> assets
                tokensOf successor `shouldBe` tokensOf (outputWith (subWorld sub) (subExpected sub))
            it "control: a transaction that is not the one submitted is not the one the evaluation is bound to, though the ledger accepts it too" $ do
                sub <- advanceSubmitting
                move <- either (fail . show) (pure . fst) (planOver (subWorld sub) (subLive sub) (writtenBy [base]) (stream [base, partial]))
                (other, otherAnswers, _, _) <- judgedMove (subWorld sub) move
                accepts otherAnswers `shouldBe` True
                txIdTx other `shouldNotBe` advancedTransaction (subAdvanced sub)
                txIdTx other `shouldNotBe` txIdTx (subTx sub)
            it "control: an omitted purpose, and a purpose the ledger cannot run, are not accepted purposes" $ do
                sub <- advanceSubmitting
                purposes <- requiredPurposes sub
                (fact, _) <- attestedPolicyIds (subWorld sub)
                answers <- evaluatedUnder (subUtxo sub) (subTx sub)
                everyPurposeAccepted (subTx sub) answers purposes `shouldBe` True
                -- the fact policy's purpose left out of the answers
                everyPurposeAccepted (subTx sub) (Map.delete (purposeOf (subTx sub) (Minting fact)) answers) purposes `shouldBe` False
                -- the fact policy not published where the transaction reads it: the ledger cannot run that purpose
                let factReference = Set.toList (subTx sub ^. bodyTxL . referenceInputsTxBodyL)
                    unpublished = Map.filterWithKey (\ref _ -> ref `notElem` factReference) (subUtxo sub)
                missing <- evaluatedUnder unpublished (subTx sub)
                everyPurposeAccepted (subTx sub) missing purposes `shouldBe` False
    describe "the events the fixtures write" $
        it "verify under the keys the seeds name, over their exact bytes" $ do
            events <- either fail pure (streamEvents (stream [base, partial]))
            partialEvent <- maybe (fail "no rotation") pure (lastMay events)
            IntSet.fromList [i | (i, sig) <- streamSignatures partialEvent, Just key <- [atMay (map publicRaw [0x20, 0x23]) i], verifyEd25519 key (streamRaw partialEvent) sig]
                `shouldBe` IntSet.fromList [0, 1]
  where
    isWriterUnreadable = \case
        Just (WriterUnreadable _) -> True
        _ -> False

-- | The 32 raw bytes of the digest an event names, which the event's own recomputed digest equals.
rawDigestOf :: Made -> ByteString
rawDigestOf made = case parsePrimitive (madeDigest made) of
    Right (SelfAddressing raw, _) -> raw
    _ -> error "an event's digest is a digest"

{- | The transaction the builder writes for a move over the registry of the world, and what the ledger says of each
purpose of it: the deployed registry's scripts and policies, published as reference scripts, and the payer's outputs.
-}
judgedMove :: World -> CheckpointMove -> IO (ConwayTx, Evaluation.Answers, PolicyID, PolicyID)
judgedMove world move = do
    (params, chain, tx) <- moveTransaction world move
    (factPolicy, changePolicy) <- attestedPolicyIds world
    pure (tx, Evaluation.evaluated params chain tx, factPolicy, changePolicy)

-- | The transaction the builder writes for a move over the registry of the world, and what it is judged against.
moveTransaction :: World -> CheckpointMove -> IO (PParams ConwayEra, Map.Map TxIn (TxOut ConwayEra), ConwayTx)
moveTransaction world move = do
    let deployed = worldDeployed world
    ledger <- readIORef (worldChain world)
    deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))
    policies <- maybe (fail "the registry has no attestation policies") pure (deploymentPolicies deployment)
    params <- Evaluation.parameters
    let payer = walletOf 0x10
        carrying n artifact =
            ( txIn n
            , mkBasicTxOut (payerAddress payer) (MaryValue (Coin 20_000_000) mempty)
                & referenceScriptTxOutL .~ SJust (scriptOfProgram (artifactProgram artifact))
            )
        -- a registry deployed with a fault bound asks its moves for the authenticated configuration it was deployed with
        configurationRef = txInOfReference (recordConfiguration (deployedRecord deployed))
        configuration = (,) configurationRef <$> (riMaxEquivocators (deployedIdentity deployed) *> Map.lookup configurationRef (chainOutputs ledger))
        references =
            AttestedReferences
                (carrying 0x91 (scriptsCheckpoint (deploymentScripts deployment)))
                (carrying 0x92 (attestationFact policies))
                (carrying 0x93 (attestationChange policies))
                configuration
                Nothing
        chain = Map.fromList ([attestedCheckpointScript references, attestedFactScript references, attestedChangeScript references, moveSpent move] <> toList configuration <> payerFunds payer)
    (tx, _) <- built (advanceAttested params deployment references payer move Keep Map.empty)
    pure (params, chain, tx)

-- | The ids of the fact policy and of the change policy the registry of the world derives.
attestedPolicyIds :: World -> IO (PolicyID, PolicyID)
attestedPolicyIds world = do
    let deployed = worldDeployed world
    deployment <- either (fail . show) pure (deriveRecordedDeployment (worldBlueprint world) (deployedIdentity deployed) (deployedRecord deployed))
    policies <- maybe (fail "the registry has no attestation policies") pure (deploymentPolicies deployment)
    pure (PolicyID (artifactScriptHash (attestationFact policies)), PolicyID (artifactScriptHash (attestationChange policies)))

{- | What the advance command did over the attested fixture, and what it handed to its runtime: the transaction it
submitted, with the outputs the chain held when it was submitted (before the inputs were spent), and the chain after.
-}
data Submitted = Submitted
    { subWorld :: World
    , subLive :: CheckpointDatumV2
    , subPlanted :: TxIn
    , subAdvanced :: Advanced
    , subTx :: ConwayTx
    , subUtxo :: Map.Map TxIn (TxOut ConwayEra)
    , subAfter :: Chain
    , subExpected :: CheckpointDatumV2
    }

{- | Run the command over the live checkpoint of the first inception, with the runtime's submission recording the
transaction and the outputs the chain held at that moment.
-}
advanceSubmitting :: IO Submitted
advanceSubmitting = attestedWorld >>= advanceSubmittingOver

advanceSubmittingOver :: World -> IO Submitted
advanceSubmittingOver world = do
    live <- liveOfStream (stream [base])
    planted <- plantLive world live
    move <- either (fail . show) (pure . fst) (planOver world live (writtenBy [base]) (stream [base, partial]))
    expected <- successorOf move
    seen <- newIORef []
    let base' = runtimeOf noFaults world
        transactions = rtTransactions base'
        recording =
            transactions
                { trSubmit = \tx -> do
                    chain <- readIORef (worldChain world)
                    modifyIORef' seen (<> [(tx, chainOutputs chain)])
                    trSubmit transactions tx
                }
    outcome <- advanceRegistration (settlingThrough base'{rtTransactions = recording}) (\_ -> pure ()) (requestOf world (Right (writtenBy [base])) (stream [base, partial]))
    advanced <- either (fail . show) pure outcome
    submissions <- readIORef seen
    (tx, utxo) <- case submissions of
        [one] -> pure one
        other -> fail ("the command submitted " <> show (length other) <> " transactions, not one")
    settled <- readIORef (worldChain world)
    pure (Submitted world live planted advanced tx utxo settled expected)

{- | A rotation that adds witnesses, with its current threshold spelled to a length: two weights of one, the second written as a fraction of
the given number of digits. The bytes of the event are chosen by the number of witnesses added, the digits of the receipt threshold and the
spelling, so that a size can be hit exactly. The keys and next commitments are the partial reveal's.
-}
shapedRotation :: Int -> Int -> Int -> Made
shapedRotation count toad spelling =
    rotation
        Rotation
            { rotAid = madeAid base
            , rotSn = 1
            , rotPrior = madeDigest base
            , rotPriorNext = madeNext base
            , rotKeys = [0x20, 0x23]
            , rotThreshold = Raw ("[\"1\",\"" <> weight <> "\"]")
            , rotNext = [0x30 .. 0x34]
            , rotNextThreshold = Count 2
            , rotCuts = []
            , rotAdds = added
            , rotToad = toad
            , rotSigners = [0x20, 0x23]
            , rotWitnesses = witnesses <> added
            }
  where
    added = take count [0x80 ..]
    weight = if spelling == 0 then "1" else B8.replicate spelling '1' <> "/" <> B8.replicate spelling '1'

-- | The rotation of exactly this many bytes, found among the shapes: none is a failure of the example, not a guess.
rotationOfSize :: Int -> IO Made
rotationOfSize wanted =
    case [ event
         | count <- [8 .. 70]
         , toad <- [2, 10]
         , spelling <- [0 .. 25]
         , let event = shapedRotation count toad spelling
         , BS.length (madeEvent event) == wanted
         ] of
        event : _ -> pure event
        [] -> fail ("no rotation of " <> show wanted <> " bytes is among the shapes")

boundSpec :: Spec
boundSpec = describe "#706 a rotation of more than 1,024 bytes, up to the bound of 2,048" $ do
    let advances wanted = do
            world <- attestedWorld
            live <- liveOfStream (stream [base])
            wide <- rotationOfSize wanted
            BS.length (madeEvent wide) `shouldBe` wanted
            (move, _) <- either (fail . show) pure (planOver world live (writtenBy [base]) (stream [base, wide]))
            (_, answers, _, _) <- judgedMove world move
            answers `shouldSatisfy` accepts
    it "is planned from its export and the advance it makes is accepted by the ledger's evaluation, just over one chunk" $ advances 1_100
    it "is planned and accepted at exactly 2,048 bytes, the bound itself" $ advances 2_048
    it "is refused at 2,049 bytes, one over the bound, with the length error, before any move is planned" $ do
        world <- attestedWorld
        live <- liveOfStream (stream [base])
        tooWide <- rotationOfSize 2_049
        case planOver world live (writtenBy [base]) (stream [base, tooWide]) of
            Left refusal -> show refusal `shouldSatisfy` ("ErrLengthBound" `isInfixOf`)
            Right _ -> expectationFailure "a rotation of 2,049 bytes was planned"
