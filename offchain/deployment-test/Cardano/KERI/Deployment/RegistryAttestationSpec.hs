{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryAttestationSpec
Description : the attestation mint and burn transactions, as the builders write them and the ledger evaluates them (#731)

The transactions of the freshness attestation are built for a chain that is not the devnet and handed to the ledger's own script
evaluator, which runs the compiled attestation policy over them. Every expected verdict and every expected token name is the
generator's: the rows of "Cardano.KERI.AID.Freshness.MintVectors" are projected from the Lean oracle and the real keripy replies
and none is produced by the code under test; the facts of a twelve-witness mint are spelled out here from the inception's own text.

Layers: the row layer (every well-posed row with its signed replies, built and judged by the policy over the ledger), the lookup
of the checkpoint by the ledger provider's query, the facts datum, the burn, the replies a producer writes, and the transaction of
twelve replies against the size limit of a transaction.
-}
module Cardano.KERI.Deployment.RegistryAttestationSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..), RegistryIdentity (..), activeTokenName, stateTokenName)
import Cardano.KERI.AID.Blake3.Checkpoint (blake3Hash)
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..), liveOfInception)
import Cardano.KERI.AID.Freshness (attestationDomain)
import Cardano.KERI.AID.Freshness.Mint (MintRedeemer (..), MintRefusal (..), chainName)
import Cardano.KERI.AID.Freshness.MintVectors (MintRow (..), RowInput (..), applicationPolicy, mintRows, stateRegistryPolicy)
import Cardano.KERI.AID.Freshness.MintVectorsSpec (redeemerOf, signedOf)
import Cardano.KERI.AID.Freshness.Reply (AssembleError (..), Carried (..), ReplyParts (..), SignedReply (..), parseStream, splitReply)
import Cardano.KERI.AID.Freshness.VectorsSpec (hex)
import Cardano.KERI.Deployment.AttestationReplies (replyStream, stateOfInception, witnessText)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rule (..), inception, keyText, publicRaw)
import Cardano.KERI.Deployment.LedgerEvaluation (Purpose (..), accepts, evaluated, mintOf, parameters, refusedAt)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (
    AttestationContext (..),
    AttestationError (..),
    AttestationPolicy (..),
    burnAttestation,
    claimAttestation,
    deriveFreshnessPolicy,
    findCheckpoint,
    mintAttestation,
    mintRequest,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), ValidityPlan (..), scriptOfProgram)
import Cardano.KERI.Deployment.RegistryTransactionsSpec (built, pricedParameters, txIn, walletOf)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), loadBlueprint)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (sizeTxF)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Slotting.Slot (SlotNo (..))
import Codec.CBOR.Read (deserialiseFromBytes)
import Codec.Serialise (decode)
import Data.ByteArray.Encoding (Base (Base64URLUnpadded), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, isJust)
import Data.Set qualified as Set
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
import System.Environment (getEnv)
import Test.Hspec

-- ---------------------------------------------------------------------------
-- The context the rows were projected under
-- ---------------------------------------------------------------------------

rowContext :: AttestationContext
rowContext = AttestationContext (hex stateRegistryPolicy) (hex applicationPolicy)

policyOf :: AttestationContext -> IO AttestationPolicy
policyOf attestationContext = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    blueprint <- loadBlueprint path >>= either fail pure
    artifact <- built (deriveFreshnessPolicy blueprint attestationContext)
    pure (AttestationPolicy artifact Nothing)

policyIdOf :: AttestationPolicy -> PolicyID
policyIdOf = PolicyID . artifactScriptHash . policyArtifact

-- | The clock of the ledger evaluation: slot 1,000 is 1,700,000,000 s, a slot a second.
slotMs :: Integer -> Integer
slotMs slot = (1_699_999_000 + slot) * 1000

{- | A validity plan whose last valid instant, one millisecond before the exclusive bound of its upper slot, is the first at or after
the instant given (upwards), or the last at or before it.
-}
planAt :: Bool -> Integer -> ValidityPlan
planAt upwards instant =
    ValidityPlan
        { lowerSlot = SlotNo (fromIntegral (slot - 25))
        , upperSlot = SlotNo (fromIntegral slot)
        , lowerPosixMs = slotMs (slot - 25)
        , upperPosixMs = slotMs slot
        }
  where
    exclusive = instant + 1
    seconds = if upwards && exclusive `mod` 1000 /= 0 then exclusive `div` 1000 + 1 else exclusive `div` 1000
    slot = seconds - 1_699_999_000

scriptHashOf :: ByteString -> ScriptHash
scriptHashOf = ScriptHash . fromJust . hashFromBytes

holding :: ByteString -> ByteString -> Integer -> MultiAsset
holding policy name quantity =
    MultiAsset (Map.singleton (PolicyID (scriptHashOf policy)) (Map.singleton (AssetName (SBS.toShort name)) quantity))

dataOfHex :: String -> PLC.Data
dataOfHex h = case deserialiseFromBytes decode (BL.fromStrict (hex h)) of
    Right (rest, d) | BL.null rest -> d
    _ -> error ("not one Plutus Data item: " <> h)

holder :: Word8 -> ByteString -> ByteString -> Integer -> PLC.Data -> (TxIn, TxOut ConwayEra)
holder n policy name quantity datum =
    ( txIn n
    , mkBasicTxOut (payerAddress (walletOf 0x33)) (MaryValue (Coin 20_000_000) (holding policy name quantity))
        & datumTxOutL .~ mkInlineDatum datum
    )

mintedUnits :: ConwayTx -> [(PolicyID, ByteString, Integer)]
mintedUnits tx =
    let MultiAsset assets = mintOf tx
     in [(policy, SBS.fromShort name, quantity) | (policy, names) <- Map.toList assets, (AssetName name, quantity) <- Map.toList names]

-- | The signed replies of a row as a CESR stream: each body, its receipt couple (the witness's key and its @0B@ signature).
streamOfRow :: MintRow -> ByteString
streamOfRow r = BS.concat [srBody s <> "-CAB" <> srWitness s <> cigar (srSignature s) | s <- signedOf r]

cigar :: ByteString -> ByteString
cigar signature = convertToBase Base64URLUnpadded (BS.pack [0xd0, 0x10] <> signature)

-- | A row the builders are given: its signed replies, one checkpoint with an inline datum, a finite upper bound.
wellPosed :: MintRow -> Bool
wellPosed r =
    not (null (mrBodies r))
        && mrCodec r == "ok"
        && isJust (mrUpper r)
        && length (checkpointInputs r) == 1

-- | The inputs of a row that hold one unit of an asset with an inline datum: the checkpoint, beside the placeholders a row may carry.
checkpointInputs :: MintRow -> [RowInput]
checkpointInputs r = [i | i@RowInput{riAsset = Just _, riQuantity = 1, riDatum = Just _} <- mrInputs r]

checkpointOfRow :: MintRow -> (TxIn, TxOut ConwayEra)
checkpointOfRow r = case checkpointInputs r of
    [RowInput{riAsset = Just asset, riDatum = Just datum}] -> holder 0xc1 (hex stateRegistryPolicy) (hex asset) 1 (dataOfHex datum)
    _ -> error "a well-posed row has one checkpoint"

lastInstantOfRow :: MintRow -> Integer
lastInstantOfRow r = case mrUpper r of
    Just u -> if mrInclusive r then u else u - 1
    Nothing -> error "a well-posed row has an upper bound"

-- ---------------------------------------------------------------------------
-- The spec
-- ---------------------------------------------------------------------------

spec :: Spec
spec = describe "#731 the attestation mint and burn transactions" $ do
    rowLayer
    lookupLayer
    producerLayer
    factsDatum
    burnLayer
    twelveReplies
    datesLayer

rowLayer :: Spec
rowLayer = describe "every well-posed row of the oracle, with its signed replies" $ do
    let accepted = [r | r <- mintRows, wellPosed r, mrChain r == "minted"]
        refusals = map chainName [minBound .. maxBound :: MintRefusal]
        refused = [r | r <- mintRows, wellPosed r, mrChain r /= "minted", mrChain r `elem` refusals]
        finiteUpper (ValidityInterval _ upper) = case upper of
            SJust _ -> True
            SNothing -> False
    it "says which rows reach the transaction layer, which stop at the codec and which this layer does not exercise" $ do
        let codecRefused = [r | r <- mintRows, not (null (mrBodies r)), mrCodec r /= "ok", length (checkpointInputs r) == 1]
            exercised = length accepted + length refused + length codecRefused
        -- the rows of the oracle, as the committed vectors carry them: 68 are read from a stream, built and accepted by the policy under the
        -- ledger's evaluation; 47 are refused by the builder and by the policy; 71 stop at the codec, which names the Lean's clause; the other 131
        -- keep no signed replies (the empty and expired ones), or no single checkpoint, or no finite upper bound, and are judged by the row tests
        -- of the policy itself
        (length mintRows, length accepted, length refused, length codecRefused, length mintRows - exercised) `shouldBe` (317, 68, 47, 71, 131)
    it "has accepted rows, and refused rows of the clauses a stale state and a forged signature are" $ do
        length accepted `shouldSatisfy` (>= 4)
        Set.fromList (map mrChain refused) `shouldSatisfy` (\clauses -> Set.fromList ["notCheckpointState", "replyNotHeld"] `Set.isSubsetOf` clauses)
    it "refuses the replies of each row the codec refuses, with the clause the oracle names, before any transaction" $ do
        let codecRefused = [r | r <- mintRows, not (null (mrBodies r)), mrCodec r /= "ok", length (checkpointInputs r) == 1]
        length codecRefused `shouldSatisfy` (>= 3)
        mapM_
            ( \r -> do
                let redeemer = redeemerOf r
                    checkpoint = checkpointOfRow r
                    got = mintRequest (rdSeed redeemer) (rdAid redeemer) (snd checkpoint) (streamOfRow r)
                    clause = case got of
                        Left (RepliesRefused SameWitnessTwice) -> "duplicateWitness"
                        Left (RepliesRefused WitnessNotListed) -> "unlistedWitness"
                        Left (RepliesRefused RepliesDisagree) -> "disagreeingReplies"
                        Left (RepliesRefused NoRepliesToAssemble) -> "noReplies"
                        Left other -> show other
                        Right _ -> "assembled"
                clause `shouldBe` mrCodec r
            )
            codecRefused
    it "builds each accepted row as one mint of the token the oracle names, and the policy accepts it" $ do
        policy <- policyOf rowContext
        params <- parameters
        mapM_
            ( \r -> do
                let checkpoint = checkpointOfRow r
                    redeemer = redeemerOf r
                    plan = planAt True (lastInstantOfRow r)
                request <- built (mintRequest (rdSeed redeemer) (rdAid redeemer) (snd checkpoint) (streamOfRow r))
                request `shouldBe` redeemer
                (tx, _) <- built (mintAttestation pricedParameters rowContext policy (walletOf 0x10) checkpoint request plan Map.empty)
                mintedUnits tx `shouldBe` [(policyIdOf policy, hex (mrClaimed r), 1)]
                (tx ^. bodyTxL . referenceInputsTxBodyL) `shouldSatisfy` Set.member (fst checkpoint)
                (tx ^. bodyTxL . vldtTxBodyL) `shouldSatisfy` finiteUpper
                evaluated params (Map.fromList (checkpoint : payerFunds (walletOf 0x10))) tx `shouldSatisfy` accepts
            )
            accepted
    it "refuses each refused row before building, with the oracle's name, and the policy refuses what is claimed anyway" $ do
        policy <- policyOf rowContext
        params <- parameters
        mapM_
            ( \r -> do
                let checkpoint = checkpointOfRow r
                    redeemer = redeemerOf r
                    plan = planAt (mrChain r /= "futureDated") (lastInstantOfRow r)
                -- a checkpoint that is not live names no witness positions: the builder says so, which is the oracle's notCheckpointState
                case mintRequest (rdSeed redeemer) (rdAid redeemer) (snd checkpoint) (streamOfRow r) of
                    Right request -> request `shouldBe` redeemer
                    Left CheckpointIsNotLive -> mrChain r `shouldBe` "notCheckpointState"
                    Left other -> expectationFailure (mrId r <> ": the replies are refused by the codec: " <> show other)
                let request = redeemer
                case mintAttestation pricedParameters rowContext policy (walletOf 0x10) checkpoint request plan Map.empty of
                    Left (MintRefused refusal) -> chainName refusal `shouldBe` mrChain r
                    other -> expectationFailure (mrId r <> ": expected the refusal " <> mrChain r <> ", got " <> either show (const "a transaction") other)
                (tx, _) <-
                    built
                        ( claimAttestation
                            pricedParameters
                            policy
                            (walletOf 0x10)
                            checkpoint
                            request
                            (hex (mrClaimed r))
                            (PLC.Constr 0 [])
                            plan
                            Map.empty
                        )
                let answers = evaluated params (Map.fromList (checkpoint : payerFunds (walletOf 0x10))) tx
                answers `shouldSatisfy` (not . accepts)
                refusedAt tx answers (Minting (policyIdOf policy)) `shouldBe` True
            )
            refused

-- | The checkpoint is found by the ledger provider's query for the identifier's representative asset, and only when it is the one live holder.
lookupLayer :: Spec
lookupLayer = describe "finding the checkpoint through the provider's query" $ do
    let row = case [r | r <- mintRows, mrId r == "real_sn1_all_six"] of
            r : _ -> r
            [] -> error "no row real_sn1_all_six"
        redeemer = redeemerOf row
        live = checkpointOfRow row
        asset = case checkpointInputs row of
            [RowInput{riAsset = Just a}] -> (PolicyID (scriptHashOf (hex stateRegistryPolicy)), AssetName (SBS.toShort (hex a)))
            _ -> error "the row has one asset"
        find outputs = do
            asked <- newIORef []
            result <- findCheckpoint (\query -> modifyIORef' asked (query :) >> outputs) rowContext (rdSeed redeemer) (rdAid redeemer)
            (,) result <$> readIORef asked
        assetNameOfRow = case checkpointInputs row of
            [RowInput{riAsset = Just a}] -> hex a
            _ -> error "the row has one asset"
        liveDatumOfRow = case checkpointInputs row of
            [RowInput{riDatum = Just d}] -> dataOfHex d
            _ -> error "the row has one datum"
        pendingLike = holder 0xc2 (hex stateRegistryPolicy) assetNameOfRow 1 (PLC.Constr 0 [])
    it "asks for the representative asset the oracle names for the registry's seed and the identifier, and takes the one live holder" $ do
        (result, asked) <- find (pure (Right [live]))
        result `shouldBe` Right live
        asked `shouldBe` [HoldingAsset asset]
    it "refuses when nothing holds it" $ do
        (result, _) <- find (pure (Right []))
        result `shouldBe` Left NoCheckpointHolder
    it "refuses to choose between two holders" $ do
        (result, _) <- find (pure (Right [live, (txIn 0xc3, snd live)]))
        result `shouldBe` Left (SeveralCheckpointHolders 2)
    it "refuses a holder whose datum is not a live checkpoint" $ do
        (result, _) <- find (pure (Right [pendingLike]))
        result `shouldBe` Left CheckpointIsNotLive
    it "does not take a live holder of another asset for the checkpoint" $ do
        let anotherAsset = holder 0xc5 (hex stateRegistryPolicy) (BS.replicate 32 0x99) 1 liveDatumOfRow
        (result, _) <- find (pure (Right [anotherAsset]))
        result `shouldBe` Left NoCheckpointHolder
    it "refuses two units of the asset held with a live datum" $ do
        let twoUnits = holder 0xc6 (hex stateRegistryPolicy) assetNameOfRow 2 liveDatumOfRow
        (result, _) <- find (pure (Right [twoUnits]))
        result `shouldBe` Left CheckpointIsNotLive
    it "carries a failure of the read" $ do
        (result, _) <- find (pure (Left (BackendReadFailure "down")))
        result `shouldBe` Left (CheckpointNotRead (BackendReadFailure "down"))

-- ---------------------------------------------------------------------------
-- Twelve witnesses made from seeds
-- ---------------------------------------------------------------------------

witnessSeeds :: [Word8]
witnessSeeds = [20 .. 31]

twelveInception :: Inception
twelveInception = Inception [1] (Count 1) [2] (Count 1) witnessSeeds 9 []

seedOfJourney :: OutputReference
seedOfJourney = OutputReference (BS.replicate 32 0x77) 0

data Synthetic = Synthetic
    { synMade :: Made
    , synCheckpoint :: (TxIn, TxOut ConwayEra)
    , synRegistry :: ByteString
    , synStream :: ByteString
    }

startMs :: Integer
startMs = 1_800_000_000_000

synthetic :: Int -> IO Synthetic
synthetic n = do
    let made = inception twelveInception{icpWitnesses = take n witnessSeeds, icpToad = max 1 (n * 3 `div` 4)}
        spec' = twelveInception{icpWitnesses = take n witnessSeeds, icpToad = max 1 (n * 3 `div` 4)}
    export <- either fail pure (parseInceptionExport (madeMessage made))
    let datum = case toBuiltinData (V2 (liveOfInception (BS.replicate 29 0x01) 0 (inceptionDatum export) (inceptionQualified export))) of
            BuiltinData d -> d
        registry = stateTokenName seedOfJourney (acApplicationPolicy rowContext)
        name = activeTokenName (RegistryIdentity (acStatePolicy rowContext) registry) (madeAid made)
        state = stateOfInception spec' made
        stream =
            BS.concat
                [replyStream state w (startMs + i * 1000) (startMs - 60_000) | (i, w) <- zip [0 ..] (take n witnessSeeds)]
    pure
        Synthetic
            { synMade = made
            , synCheckpoint = holder 0xc4 (acStatePolicy rowContext) name 1 datum
            , synRegistry = registry
            , synStream = stream
            }

-- | The replies a producer writes are read by the slice 2 codec as the replies of their witnesses.
producerLayer :: Spec
producerLayer = describe "the replies a test witness signs" $
    it "are read by the codec of the mint, each as the reply of its witness, for the identifier and the facts the inception states" $ do
        s <- synthetic 3
        signed <- either (fail . show) pure (parseStream (synStream s))
        map srWitness signed `shouldBe` map witnessText (take 3 witnessSeeds)
        mapM_
            ( \reply -> do
                (aid, carried, parts) <- either (fail . show) pure (splitReply reply)
                aid `shouldBe` madeAid (synMade s)
                cdK carried `shouldBe` [keyText codeD 1]
                cdEeS carried `shouldBe` "0"
                rpWitness parts `shouldBe` srWitness reply
            )
            signed

factsDatum :: Spec
factsDatum = describe "the datum of the output that holds the token" $
    it "is the record the token name hashes: the facts of the replies, the registry and the identifier" $ do
        s <- synthetic 3
        policy <- policyOf rowContext
        request <- built (mintRequest seedOfJourney (madeAid (synMade s)) (snd (synCheckpoint s)) (synStream s))
        let plan = planAt True (startMs + 3000)
        (tx, _) <- built (mintAttestation pricedParameters rowContext policy (walletOf 0x10) (synCheckpoint s) request plan Map.empty)
        let tokenOutputs = [out | out <- toList (tx ^. bodyTxL . outputsTxBodyL), heldBy policy out]
            nextDigest = blake3Hash (qb64Verkey (publicRaw 2))
        case tokenOutputs of
            [out] ->
                datumOf out
                    `shouldBe` Just
                        ( PLC.Constr
                            0
                            [ PLC.B attestationDomain
                            , PLC.B (synRegistry s)
                            , PLC.B (madeAid (synMade s))
                            , PLC.I 0
                            , PLC.B (madeDigest (synMade s))
                            , PLC.I 0
                            , PLC.Constr 0 [PLC.List [PLC.B (keyText codeD 1)], PLC.Constr 0 [PLC.I 1]]
                            , PLC.Constr 0 [PLC.List [PLC.B nextDigest], PLC.Constr 0 [PLC.I 1]]
                            , PLC.I startMs
                            , PLC.I 3
                            ]
                        )
            other -> fail ("the transaction makes " <> show (length other) <> " outputs holding the token")
  where
    heldBy policy out =
        let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
         in Map.member (policyIdOf policy) assets
    datumOf = inlineDatumOf

burnLayer :: Spec
burnLayer = describe "the burn of an attestation token" $
    it "burns the units its inputs hold, accepted by the policy, and refuses to build a burn of a unit they do not hold" $ do
        policy <- policyOf rowContext
        params <- parameters
        let PolicyID (ScriptHash h) = policyIdOf policy
            policyBytes = hashToBytes h
            name = BS.replicate 32 0x5a
            other = BS.replicate 32 0x5b
            heldOutput = holder 0xb1 policyBytes name 1 (PLC.Constr 0 [])
        (tx, _) <- built (burnAttestation pricedParameters policy (walletOf 0x10) [heldOutput] [name] Map.empty)
        mintedUnits tx `shouldBe` [(policyIdOf policy, name, -1)]
        (tx ^. bodyTxL . inputsTxBodyL) `shouldSatisfy` Set.member (fst heldOutput)
        evaluated params (Map.fromList (heldOutput : payerFunds (walletOf 0x10))) tx `shouldSatisfy` accepts
        burnAttestation pricedParameters policy (walletOf 0x10) [heldOutput] [other] Map.empty
            `shouldSatisfy` either (== NothingHeldToBurn other) (const False)
        -- a request of no name builds nothing and is refused in the builder's own error channel, not thrown
        burnAttestation pricedParameters policy (walletOf 0x10) [heldOutput] [] Map.empty
            `shouldSatisfy` either (== NoNameToBurn) (const False)
        burnAttestation pricedParameters policy (walletOf 0x10) [] [] Map.empty
            `shouldSatisfy` either (== NoNameToBurn) (const False)

twelveReplies :: Spec
twelveReplies = describe "twelve replies of twelve witnesses" $
    it "mint in one transaction under the size limit of a transaction, with the policy published as a reference script" $ do
        s <- synthetic 12
        policy0 <- policyOf rowContext
        params <- parameters
        let published =
                ( txIn 0xd1
                , mkBasicTxOut (payerAddress (walletOf 0x34)) (MaryValue (Coin 80_000_000) mempty)
                    & referenceScriptTxOutL .~ SJust (scriptOfProgram (artifactProgram (policyArtifact policy0)))
                )
            policy = policy0{policyReference = Just published}
        request <- built (mintRequest seedOfJourney (madeAid (synMade s)) (snd (synCheckpoint s)) (synStream s))
        length (rdReplies request) `shouldBe` 12
        map rpPosition (rdReplies request) `shouldBe` [0 .. 11]
        let plan = planAt True (startMs + 12_000)
        (tx, _) <- built (mintAttestation pricedParameters rowContext policy (walletOf 0x10) (synCheckpoint s) request plan Map.empty)
        evaluated params (Map.fromList (published : synCheckpoint s : payerFunds (walletOf 0x10))) tx `shouldSatisfy` accepts
        (tx ^. bodyTxL . referenceInputsTxBodyL) `shouldBe` Set.fromList [fst published, fst (synCheckpoint s)]
        fromIntegral (tx ^. sizeTxF) `shouldSatisfy` (<= (16_384 :: Integer))

{- | Replies dated after the last valid instant of the transaction are refused (the Lean's @mint_dates_bounded@): by the builder before it
builds, and by the policy when the same name is claimed under an earlier bound.
-}
datesLayer :: Spec
datesLayer = describe "the date of the replies against the upper bound of the transaction" $
    it "accepts replies dated up to the last valid instant, and refuses the replies of a later date in the builder and in the policy" $ do
        s <- synthetic 3
        policy <- policyOf rowContext
        params <- parameters
        request <- built (mintRequest seedOfJourney (madeAid (synMade s)) (snd (synCheckpoint s)) (synStream s))
        let late = planAt True (startMs + 2000)
            early = planAt False (startMs + 1500)
            utxo = Map.fromList (synCheckpoint s : payerFunds (walletOf 0x10))
        (tx, _) <- built (mintAttestation pricedParameters rowContext policy (walletOf 0x10) (synCheckpoint s) request late Map.empty)
        evaluated params utxo tx `shouldSatisfy` accepts
        case mintAttestation pricedParameters rowContext policy (walletOf 0x10) (synCheckpoint s) request early Map.empty of
            Left (MintRefused FutureDated) -> pure ()
            other -> expectationFailure ("expected futureDated, got " <> either show (const "a transaction") other)
        case mintedUnits tx of
            [(_, name, 1)] -> do
                (claimed, _) <- built (claimAttestation pricedParameters policy (walletOf 0x10) (synCheckpoint s) request name (PLC.Constr 0 []) early Map.empty)
                let answers = evaluated params utxo claimed
                refusedAt claimed answers (Minting (policyIdOf policy)) `shouldBe` True
            other -> fail ("the accepted mint is not one unit of one name: " <> show other)
