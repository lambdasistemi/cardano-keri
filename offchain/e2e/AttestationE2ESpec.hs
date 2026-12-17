{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : AttestationE2ESpec
Description : The freshness attestation on a protocol devnet: mint, read, burn (#731)

A checkpoint a production booking and fold delivered, with the witnesses whose seeds the journey holds, is attested by the builder
of "Cardano.KERI.Deployment.Registry.Transaction.Attestation": the witnesses' replies are signed here by their keys, the checkpoint is
found through the ledger provider's query, the policy is published as a reference script and the mint is settled by the node. An
example consumer of the test release (@consumer_attestation_example_test_release@, outside the shipped blueprint) reads the token
beside the checkpoint as a reference input, twice with the same token.

Every refusal is a phase-2 failure of one script, the policy's or the consumer's: its transaction passes every ledger rule. The
refusals the Lean names are checked against the library's own verdict over what the chain holds ('fresh'), so that a refusal is
attributed to the clause that fails and to no other. The burn of a unit the inputs do not hold is refused by the ledger's balance.

The transaction of the twelve witnesses is measured against the size limit of a transaction and its bytes are reported.
-}
module AttestationE2ESpec (spec) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (stateTokenName)
import Cardano.KERI.AID.Checkpoint.Advance (AdvanceEvidence (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatumV2 (..), KeyStateView (..), blake2b_256)
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.Checkpoint.Registration (RegistrationEvidence (..), qb64WitnessVerkey)
import Cardano.KERI.AID.Freshness (
    Comparison (..),
    PresentedAttestation,
    Refusal (..),
    attestationData,
    attestationName,
    fresh,
    leanName,
    walletRequirement,
 )
import Cardano.KERI.AID.Freshness qualified as Fresh
import Cardano.KERI.AID.Freshness.Mint (MintRedeemer (..), UpperBound (..), mintVerdict)
import Cardano.KERI.AID.Freshness.Mint qualified as Mint
import Cardano.KERI.AID.Freshness.Reply (ReplyParts (..))
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.Deployment.AttestationReplies (State, replyStream, replyStreamOfSeed, stateOfEvent, stateOfInception, witnessTextOfSeed)
import Cardano.KERI.Deployment.KEL (InceptionExport (..), parseInceptionExport)
import Cardano.KERI.Deployment.KelFixtures (Inception (..), Made (..), Rule (..), inception)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (
    AttestationContext (..),
    AttestationPolicy (..),
    burnAttestation,
    claimAttestation,
    deriveFreshnessPolicy,
    findCheckpoint,
    mintAttestation,
    mintRequest,
    observedOutputOf,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex)
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..), scriptOfProgram)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), loadBlueprint)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (mintTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.E2E.Setup (addKeyWitness)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (Provider (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import ConsumerE2ESpec (
    Consumer (..),
    Utxo,
    adaOf,
    attestationConsumerOf,
    awaitOutputs,
    failedClauses,
    lockOutput,
    maturityWindowMs,
    observedOutput,
    outputsOf,
    refusedInScript,
    scriptHashBytes,
    spendTxWith,
    submitOk,
 )
import Control.Monad (unless, when)
import E2E.Smuggle (smuggleAccepted, smuggleTx, smuggling)
import Data.Aeson (Value (..), eitherDecode, eitherDecodeFileStrict)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.ByteArray.Encoding (Base (Base16), convertFromBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.List (isInfixOf, sortOn)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Ord (Down (..))
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Data.Word (Word8)
import E2E.Checkpoint.Builders (
    RotateStoryFixture (..),
    loadRotateStoryFixture,
    roleAddress,
    signedRotateEvidence,
    submitTwoPassAdvance,
    tipValidity,
 )
import E2E.Checkpoint.Devnet (
    CheckpointEnv (..),
    CheckpointInput (..),
    Party (..),
    Submission (..),
    dbg,
    deployReferenceScript,
    hasAsset,
    nowMs,
    ownerParty,
    payerOf,
    pollOutput,
    refusedAt,
    registrySeed,
    requireJust,
    requireMoveReferences,
    resolveAttestedBlueprintPath,
    stagedCheckpointDevnet,
    submitTwoPassReported,
    withinSecs,
 )
import E2E.Checkpoint.Scenarios (
    holdsCheckpointToken,
    productionRegisterScenarioWithReference,
    settledAdvance,
 )
import E2E.Registry.Library (awaitChainTime, consumerParty)
import Lens.Micro ((%~), (&), (^.))
import Paths_cardano_keri (getDataFileName)
import PlutusCore.Data qualified as PLC
import Singular.Registry.LedgerProvider (OutputQuery (..), ReadFailure (..))
import Singular.State.Assemble (inlineDatumOf)
import Test.Hspec

spec :: Spec
spec = describe "#731 the freshness attestation on the local chain" $ do
    around stagedCheckpointDevnet $
        it
            "mints the attestation of a genuinely registered checkpoint, refuses a future-dated mint and, after an advance, the replies of the state before it"
            mintJourney
    around stagedCheckpointDevnet $
        it
            "is read twice by the example consumer, which refuses a spend without the attestation, with an old one and with the attestation of the state before an advance; the holder burns it, and a burn of a unit not held is refused by the ledger"
            readJourney
    around stagedCheckpointDevnet $
        it
            "mints twelve replies of twelve witnesses in one transaction, with the policy as a reference script, and reports its bytes against the size limit"
            twelveWitnessJourney

-- ---------------------------------------------------------------------------
-- The context of the registry the devnet holds
-- ---------------------------------------------------------------------------

contextOf :: CheckpointEnv -> AttestationContext
contextOf env = AttestationContext (scriptHashBytes (envStateHash env)) (scriptHashBytes (envApplicationHash env))

-- | The provider's query for the outputs holding an asset, answered from the checkpoint address of the devnet.
readerOf :: CheckpointEnv -> OutputQuery -> IO (Either ReadFailure [Utxo])
readerOf env = \case
    HoldingAsset (policy, AssetName name) -> do
        outputs <- withinSecs 30 "query the checkpoint address" (queryUTxOs (envProvider env) (roleAddress env Active))
        pure (Right [out | out@(_, o) <- outputs, hasAsset policy (SBS.fromShort name) o])
    other -> pure (Left (BackendReadFailure (T.pack ("the devnet's reader answers the representative asset only: " <> show other))))

-- | The attestation policy applied to the context, published as a reference script by the owner.
publishedPolicy :: CheckpointEnv -> IO AttestationPolicy
publishedPolicy env = do
    blueprint <- resolveAttestedBlueprintPath >>= loadBlueprint >>= either fail pure
    artifact <- either fail pure (deriveFreshnessPolicy blueprint (contextOf env))
    published <- deployReferenceScript env "freshness_attestation reference deployment" (scriptOfProgram (artifactProgram artifact))
    pure (AttestationPolicy artifact (Just published))

policyIdOf :: AttestationPolicy -> PolicyID
policyIdOf = PolicyID . artifactScriptHash . policyArtifact

-- ---------------------------------------------------------------------------
-- The witnesses of the registered fixture
-- ---------------------------------------------------------------------------

-- | The 32-byte seeds of the witnesses of the advance story's inception, in the order of its witness list.
witnessSeedsOfStory :: IO [ByteString]
witnessSeedsOfStory = do
    path <- getDataFileName "test/keri-fixtures/fixtures/advance.json"
    root <- eitherDecodeFileStrict path >>= either fail pure :: IO Value
    let atKey key = \case
            Object o | Just v <- KeyMap.lookup (Key.fromString key) o -> Right v
            _ -> Left (key <> " is missing")
    seeds <- either fail pure (atKey "adv_wit_2key" root >>= atKey "signer_seeds" >>= atKey "witness_outgoing")
    case seeds of
        Array items ->
            traverse
                ( \case
                    Object o | Just (String hexText) <- KeyMap.lookup "seed_hex" o -> either fail pure (convertFromBase Base16 (TE.encodeUtf8 hexText))
                    other -> fail ("a witness seed is not a hexadecimal text: " <> show other)
                )
                (toList items)
        _ -> fail "the witness seeds are not a list"

-- | The facts of the inception the registration booked, from the event's own text.
stateOfRegistered :: InceptionExport -> IO State
stateOfRegistered export = do
    event <- either fail pure (eitherDecode (BL.fromStrict (reEventBytes (inceptionEvidence export))))
    either fail pure (stateOfEvent event)

-- ---------------------------------------------------------------------------
-- Readings of the example consumer
-- ---------------------------------------------------------------------------

-- | The example consumer for a registry's identifier, the attestation policy and a window in minutes.
attestationConsumer :: CheckpointEnv -> PolicyID -> ByteString -> Integer -> IO Consumer
attestationConsumer env (PolicyID (ScriptHash policy)) aid = attestationConsumerOf env aid (hashToBytes policy)

-- | What a reading is expected to leave: the node settles it, or the named refusal of the library's check.
data Expected = Settles | Refused Refusal
    deriving stock (Eq, Show)

{- | Read the checkpoint and the attestation (if any) with the consumer, judged at an upper bound. Three things must agree: the story, the
library's @fresh@ over what the chain holds (with the consumer predicate's clauses all holding, so that a refusal is the freshness's and no
other), and the node, which settles a spend or refuses it in the consumer script alone.
-}
reading ::
    CheckpointEnv ->
    Consumer ->
    -- | the window of the consumer, in minutes
    Integer ->
    PolicyID ->
    CheckpointInput ->
    Maybe (PresentedAttestation, Utxo) ->
    Expected ->
    String ->
    IO ()
reading env consumer window (PolicyID (ScriptHash policy)) input attestation expected label = do
    let prov = envProvider env
        key = partyKey consumerParty
        checkpoint = checkpointUtxo input
    awaitChainTime env label (lvBornAt (checkpointFacts input) + maturityWindowMs + 200)
    plan <- tipValidity env label
    (locked, collateral) <- lockOutput env consumer
    fee <-
        withinSecs 30 (label <> ": query the consumer wallet") (queryUTxOs prov (partyAddr consumerParty))
            >>= \wallet -> case sortOn (Down . adaOf . snd) (filter ((/= fst collateral) . fst) wallet) of
                [] -> fail (label <> ": no fee output")
                (u : _) -> pure u
    let references = Set.fromList (fst checkpoint : [fst out | Just (_, out) <- [attestation]])
        upper = upperPosixMs plan - 1
        registry = stateTokenName (registrySeed env) (scriptHashBytes (envApplicationHash env))
        library = Fresh.Consumer (hashToBytes policy) registry
        verdict =
            fresh
                library
                (Just (walletRequirement window))
                Establishment
                upper
                (fst <$> attestation)
                (fromMaybe (PLC.I 0) (inlineDatumOf (snd checkpoint)))
                (map (observedOutput . snd) (checkpoint : [out | Just (_, out) <- [attestation]]))
        clauses = failedClauses (cnContext consumer) (lowerPosixMs plan) (snd checkpoint)
    unless (null clauses) $
        fail (label <> ": the consumer predicate fails " <> show clauses <> " before the attestation is looked at")
    case (expected, verdict) of
        (Settles, Right ()) -> pure ()
        (Refused r, Left r') | r == r' -> pure ()
        _ -> fail (label <> ": the story names " <> show expected <> "; the library's check over the chain's outputs gives " <> either leanName (const "accepted") verdict)
    tx <-
        withinSecs 60 (label <> ": build the spend") $
            spendTxWith
                prov
                (cnProgram consumer)
                (cnHash consumer)
                (partyAddr consumerParty)
                locked
                fee
                collateral
                references
                (ValidityInterval (SJust (lowerSlot plan)) (SJust (upperSlot plan)))
    case expected of
        Settles -> do
            txId <- submitOk (envSubmitter env) key label tx
            _ <- awaitOutputs prov (outputsOf txId [0])
            dbg (label <> ": settled as " <> show txId)
        Refused _ -> refusedInScript (envSubmitter env) key (cnHash consumer) label tx

-- ---------------------------------------------------------------------------
-- The journey
-- ---------------------------------------------------------------------------

-- | The name of the one unit a mint transaction minted under the policy.
mintedName :: ConwayTx -> PolicyID -> IO ByteString
mintedName tx policy =
    let MultiAsset assets = tx ^. bodyTxL . mintTxBodyL
     in case [SBS.fromShort n | Just names <- [Map.lookup policy assets], (AssetName n, 1) <- Map.toList names] of
            [name] -> pure name
            other -> fail ("the mint is not one unit of one name: " <> show other)

-- | A genuinely registered checkpoint of the advance story, the witnesses that hold its key state, and the policy published.
data Story = Story
    { stEnv :: CheckpointEnv
    , stFixture :: RotateStoryFixture
    , stRegistered :: CheckpointInput
    , stCheckpointRef :: (TxIn, TxOut ConwayEra)
    , stState :: State
    , stSeeds :: [ByteString]
    , stPolicy :: AttestationPolicy
    , stAid :: ByteString
    , stFound :: (TxIn, TxOut ConwayEra)
    , stParams :: PParams ConwayEra
    }

-- | Register the identifier of the advance story through the production booking and fold, and publish the policy.
registerStory :: CheckpointEnv -> IO Story
registerStory env = do
    fixture <- loadRotateStoryFixture
    (registered, checkpointRef) <- productionRegisterScenarioWithReference env (rsRegistration fixture)
    state <- stateOfRegistered (rsRegistration fixture)
    seeds <- witnessSeedsOfStory
    policy <- publishedPolicy env
    let aid = lvAid (checkpointFacts registered)
    -- the checkpoint is found by the provider's query, as the builder of a command finds it
    found <- findCheckpoint (readerOf env) (contextOf env) (registrySeed env) aid >>= either (fail . show) pure
    unless (fst found == fst (checkpointUtxo registered)) $ fail "the provider's query found another output than the one the fold delivered"
    params <- withinSecs 30 "protocol parameters" (queryProtocolParams (envProvider env))
    pure (Story env fixture registered checkpointRef state seeds policy aid found params)

-- | The replies of the witnesses, answered the given number of milliseconds ago, as one CESR stream, and what a mint of them asks.
requestAged :: Story -> Integer -> IO MintRedeemer
requestAged story = requestOf story (stSeeds story) (snd (stFound story))

-- | The replies of the given witnesses to the state of the registered inception, answered the given number of milliseconds ago, read against a checkpoint.
requestOf :: Story -> [ByteString] -> TxOut ConwayEra -> Integer -> IO MintRedeemer
requestOf story seeds checkpoint age = streamOf story seeds age >>= requestFrom story checkpoint

-- | The signed replies of the given witnesses, answered the given number of milliseconds ago, as one CESR stream.
streamOf :: Story -> [ByteString] -> Integer -> IO ByteString
streamOf story seeds age = do
    now <- nowMs
    pure (BS.concat [replyStreamOfSeed (stState story) s (now - age + 100 * i) (now - 3_600_000) | (i, s) <- zip [0 ..] seeds])

-- | What a mint of the replies of a stream asks, with the positions of the witnesses read against a checkpoint.
requestFrom :: Story -> TxOut ConwayEra -> ByteString -> IO MintRedeemer
requestFrom story checkpoint stream =
    either (fail . show) pure (mintRequest (registrySeed (stEnv story)) (stAid story) checkpoint stream)

-- | The facts of the replies the policy verifies, judged at an instant.
factsOf :: Story -> MintRedeemer -> TxOut ConwayEra -> Integer -> IO PresentedAttestation
factsOf story request checkpoint instant =
    either (fail . ("the facts of the replies are refused: " <>) . show) pure $
        mintVerdict (acStatePolicy ctx) (acApplicationPolicy ctx) request [observedOutputOf checkpoint] (Just (UpperBound instant False))
  where
    ctx = contextOf (stEnv story)

-- | An attestation minted and settled: its facts, its name and the output that holds it.
data Minted = Minted
    { mdRequest :: MintRedeemer
    , mdFacts :: PresentedAttestation
    , mdName :: ByteString
    , mdToken :: Utxo
    }

-- | Mint the attestation of the replies and wait for its token; the output carries the record the name hashes (D17).
mintSettled :: Story -> String -> MintRedeemer -> IO Minted
mintSettled story label request = do
    let env = stEnv story
        owner = ownerParty env
        policyId = policyIdOf (stPolicy story)
    submission <-
        submitTwoPassReported owner env label $ \budgets -> do
            payer <- payerOf env owner
            plan <- tipValidity env label
            either (fail . show) pure (mintAttestation (stParams story) (contextOf env) (stPolicy story) payer (stFound story) request plan budgets)
    name <- mintedName (submissionTx submission) policyId
    dbg ("D19 the mint transaction of " <> show (length (rdReplies request)) <> " replies is " <> show (submissionBytes submission) <> " bytes of 16384")
    token <- pollOutput (envProvider env) (submissionId submission) [0] (hasAsset policyId name) >>= requireJust (label <> ": the token did not settle")
    (blake2b_256 . canonicalCborData <$> inlineDatumOf (snd token)) `shouldBe` Just name
    now <- nowMs
    facts <- factsOf story request (snd (stFound story)) (now + 60_000)
    attestationName facts `shouldBe` name
    pure (Minted request facts name token)

-- | The checkpoint advances as the story's rotation says, witnessed: the one the node settles, and the successor's output.
advanceStory :: Story -> IO CheckpointInput
advanceStory story = do
    let env = stEnv story
        fixture = stFixture story
        registered = stRegistered story
        created = rsCreated fixture
        honest = signedRotateEvidence env registered fixture (rsRotationSigners fixture) (aeWitReceipts (rsUnsignedEvidence fixture))
    advanceRef <- requireMoveReferences env
    advanceTxId <- submitTwoPassAdvance env "checkpoint Advance" (stCheckpointRef story) advanceRef registered created honest
    successor <-
        pollOutput (envProvider env) advanceTxId [0, 1] (holdsCheckpointToken env created) >>= requireJust "the advance's successor did not settle"
    advanced <- settledAdvance env "Advance" registered created advanceTxId successor
    found' <- findCheckpoint (readerOf env) (contextOf env) (registrySeed env) (stAid story) >>= either (fail . show) pure
    unless (fst found' == fst (checkpointUtxo advanced)) $ fail "the provider's query did not find the advanced checkpoint"
    pure advanced

{- | Hand the chain a mint the builder would not build, and require the policy to refuse it by an executed script: the name and the
datum stated, the checkpoint the one given.
-}
refusedMint :: Story -> String -> (TxIn, TxOut ConwayEra) -> MintRedeemer -> PresentedAttestation -> IO ()
refusedMint story label checkpoint request facts = do
    let env = stEnv story
        owner = ownerParty env
    plan <- tipValidity env label
    payer <- payerOf env owner
    (tx, _) <-
        either (fail . show) pure $
            claimAttestation (stParams story) (stPolicy story) payer checkpoint request (attestationName facts) (attestationData facts) plan Map.empty
    refusedAt env label owner (ConwayMinting (AsIx (mintingIndex (policyIdOf (stPolicy story)) (tx ^. bodyTxL . mintTxBodyL)))) tx

{- | Mint on a genuinely registered checkpoint; a mint whose replies are dated after the transaction's last instant is refused by the
policy; after the checkpoint advances, the replies of the state before it mint nothing.
-}
mintJourney :: CheckpointEnv -> IO ()
mintJourney env = do
    story <- registerStory env
    fresh' <- requestAged story 4_000
    firstMint <- mintSettled story "attestation mint" fresh'
    -- the replies are dated after the last instant of the transaction: the policy refuses the mint of their name
    plan <- tipValidity env "future-dated mint"
    now <- nowMs
    let later = upperPosixMs plan + 10_000
        futureStream = BS.concat [replyStreamOfSeed (stState story) s (later + 100 * i) (now - 3_600_000) | (i, s) <- zip [0 ..] (stSeeds story)]
    futureRequest <- either (fail . show) pure (mintRequest (registrySeed env) (stAid story) (snd (stFound story)) futureStream)
    futureFacts <- factsOf story futureRequest (snd (stFound story)) (later + 60_000)
    refusedMint story "future-dated mint" (stFound story) futureRequest futureFacts
    -- the checkpoint advances. The advance cuts a witness and shifts the others, so the stale case is built from the witnesses the
    -- successor still lists, with their positions read against the successor: the replies are held and listed, and only the state they
    -- state is the state before the advance. The attestation they make is minted on the checkpoint before the advance as a control.
    let survivors = [s | s <- stSeeds story, witnessTextOfSeed s `elem` map qb64WitnessVerkey (cdWitnesses (rsCreated (stFixture story)))]
    length survivors `shouldSatisfy` (\n -> n >= 1 && n < length (stSeeds story))
    survivorsStream <- streamOf story survivors 4_000
    survivorsMint <- requestFrom story (snd (stFound story)) survivorsStream >>= mintSettled story "attestation mint (the witnesses the advance keeps)"
    advanced <- advanceStory story
    staleRequest <- requestFrom story (snd (checkpointUtxo advanced)) survivorsStream
    -- the same signed replies, the same facts, other positions: nothing but the state differs from the mint that settled
    rdCarried staleRequest `shouldBe` rdCarried (mdRequest survivorsMint)
    map rpWitness (rdReplies staleRequest) `shouldBe` map rpWitness (rdReplies (mdRequest survivorsMint))
    map rpSignature (rdReplies staleRequest) `shouldBe` map rpSignature (rdReplies (mdRequest survivorsMint))
    -- the counterpart of the policy, which checks the clauses in the Lean order, names the state clause for these inputs: every clause
    -- before it (a reply not held, a witness twice or not listed) holds
    now' <- nowMs
    mintVerdict (acStatePolicy (contextOf env)) (acApplicationPolicy (contextOf env)) staleRequest [observedOutputOf (snd (checkpointUtxo advanced))] (Just (UpperBound (now' + 60_000) False))
        `shouldBe` Left Mint.NotCheckpointState
    -- the control that shows the isolation matters: the replies of all the witnesses, with the positions they had before the advance, fail at
    -- their witness position against the successor (a reply not held), before the state is reached
    mintVerdict (acStatePolicy (contextOf env)) (acApplicationPolicy (contextOf env)) (mdRequest firstMint) [observedOutputOf (snd (checkpointUtxo advanced))] (Just (UpperBound (now' + 60_000) False))
        `shouldBe` Left Mint.ReplyNotHeld
    refusedMint story "stale-state mint" (checkpointUtxo advanced) staleRequest (mdFacts survivorsMint)

{- | The example consumer reads the attestation beside the checkpoint, twice with the one token, and refuses a spend with no
attestation, with an old one and, once the checkpoint has advanced, with the attestation of the state before; the holder burns, and a
burn of a unit the inputs do not hold is refused by the ledger.
-}
readJourney :: CheckpointEnv -> IO ()
readJourney env = do
    story <- registerStory env
    let owner = ownerParty env
        policyId = policyIdOf (stPolicy story)
        registered = stRegistered story
    freshMint <- requestAged story 4_000 >>= mintSettled story "attestation mint (now)"
    oldMint <- requestAged story 1_200_000 >>= mintSettled story "attestation mint (twenty minutes old)"
    consumer <- attestationConsumer env policyId (stAid story) 5
    wide <- attestationConsumer env policyId (stAid story) 30
    let read' = reading env consumer 5 policyId
        readWide = reading env wide 30 policyId
    read' registered (Just (mdFacts freshMint, mdToken freshMint)) Settles "consume: the attestation (first spend)"
    read' registered (Just (mdFacts freshMint, mdToken freshMint)) Settles "consume: the same attestation (second spend)"
    read' registered Nothing (Refused NoAttestation) "consume: no attestation"
    read' registered (Just (mdFacts oldMint, mdToken oldMint)) (Refused TooOld) "consume: an attestation older than the window"
    -- one attestation, two windows: the same twenty-minute-old attestation is accepted by the contract of thirty minutes and refused by the one of five
    readWide registered (Just (mdFacts oldMint, mdToken oldMint)) Settles "consume: the same old attestation under a window of thirty minutes"
    advanced <- advanceStory story
    read' advanced (Just (mdFacts freshMint, mdToken freshMint)) (Refused NotCheckpointState) "consume: the attestation of the state before the advance"
    -- the holder burns the old token; a burn of a unit the inputs do not hold is refused by the ledger, not by the policy
    payer <- payerOf env owner
    -- with the additions on, the holder burns the other attestation it holds in the same transaction
    both <- smuggling
    let chosen = [oldMint] <> [freshMint | both]
    (burn, _) <- either (fail . show) pure (burnAttestation (stParams story) (stPolicy story) payer (map mdToken chosen) (map mdName chosen) Map.empty)
    let greedy = burn & bodyTxL . mintTxBodyL %~ (<> unitOf policyId (mdName freshMint) (-1))
    refusedByTheLedger env owner "burn of a unit the inputs do not hold" greedy
    burned <- smuggleTx (envProvider env) (partyAddr owner) "burn" burn
    burnId <- submitOk (envSubmitter env) (partyKey owner) "burn" burned
    smuggleAccepted (envProvider env) "burn" burned
    _ <- awaitOutputs (envProvider env) (outputsOf burnId [0])
    held <- withinSecs 30 "query the owner" (queryUTxOs (envProvider env) (partyAddr owner))
    when (any (hasAsset policyId (mdName oldMint) . snd) held) $ fail "the burnt unit is still held"
  where
    unitOf policy name quantity = MultiAsset (Map.singleton policy (Map.singleton (AssetName (SBS.toShort name)) quantity))

-- | The node rejects the transaction in phase 1 for its balance, and not in a script.
refusedByTheLedger :: CheckpointEnv -> Party -> String -> ConwayTx -> IO ()
refusedByTheLedger env party label tx = do
    result <- withinSecs 60 ("submit " <> label) (submitTx (envSubmitter env) (addKeyWitness (partyKey party) tx))
    case result of
        Submitted txId -> expectationFailure (label <> " was accepted as " <> show txId)
        Rejected raw -> do
            let diagnostic = B8.unpack raw
            unless ("ValueNotConserved" `isInfixOf` diagnostic) $
                expectationFailure (label <> " was rejected, but not by the balance of the ledger: " <> diagnostic)
            dbg (label <> " refused by the ledger: " <> take 200 diagnostic)

-- | The transaction of twelve replies against the size limit of a transaction.
twelveWitnessJourney :: CheckpointEnv -> IO ()
twelveWitnessJourney env = do
    let prov = envProvider env
        owner = ownerParty env
        ctx = contextOf env
        seed = registrySeed env
        witnesses = [20 .. 31] :: [Word8]
        spec' = Inception [1] (Count 1) [2] (Count 1) witnesses 9 []
        made = inception spec'
    export <- either fail pure (parseInceptionExport (madeMessage made))
    (registered, _) <- productionRegisterScenarioWithReference env export
    policy <- publishedPolicy env
    let aid = lvAid (checkpointFacts registered)
        state = stateOfInception spec' made
    found <- findCheckpoint (readerOf env) ctx seed aid >>= either (fail . show) pure
    now <- nowMs
    let stream = BS.concat [replyStream state w (now - 4_000 + 100 * i) (now - 3_600_000) | (i, w) <- zip [0 ..] witnesses]
    request <- either (fail . show) pure (mintRequest seed aid (snd found) stream)
    length (rdReplies request) `shouldBe` 12
    params <- withinSecs 30 "protocol parameters" (queryProtocolParams prov)
    submission <-
        submitTwoPassReported owner env "attestation mint (twelve replies)" $ \budgets -> do
            payer <- payerOf env owner
            plan <- tipValidity env "attestation mint (twelve replies)"
            either (fail . show) pure (mintAttestation params ctx policy payer found request plan budgets)
    dbg ("D19 the mint transaction of 12 replies is " <> show (submissionBytes submission) <> " bytes of 16384")
    submissionBytes submission `shouldSatisfy` (<= 16_384)
