{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Attestation
Description : The freshness attestation as a registry's commands run it: publish, mint, read, burn (#731)

The commands @ckeri attestation publish@, @mint@, @read@ and @burn@ reach the chain only through a 'RegistryRuntime', as the other registry commands do, and
build their transactions with "Cardano.KERI.Deployment.Registry.Transaction.Attestation". What is added here is what a command does around a builder: which
registry's constants the policy is applied to, where the policy is published, which checkpoint a mint judges, which outputs a read reports and which a burn
spends.

The policy is applied to the Singular state policy and the application policy of a registry (the release constants of D8), so its id is the same for every
registry of a release and a registry deployed by an earlier release needs no new registration. It is published once, as a reference script, and the output
that carries it is recorded in a file the other commands read ('AttestationPolicyRecord').
-}
module Cardano.KERI.Deployment.Registry.Attestation (
    -- * Why a command stops
    AttestationRefusal (..),
    AttestationFailure (..),
    renderAttestationRefusal,

    -- * The policy of the registries ckeri creates
    deployedFreshnessPolicy,

    -- * Publish
    PublishRequest (..),
    Published (..),
    publishPolicy,
    minimumHolding,

    -- * Mint
    MintRequest (..),
    Minted (..),
    mintFromReplies,

    -- * Read
    Reported (..),
    Observed (..),
    factsOfDatum,
    readAttestations,

    -- * Burn
    BurnRequest (..),
    Burnt (..),
    burnHeld,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..), stateTokenName)
import Cardano.KERI.AID.Freshness (
    Attestation (..),
    Comparison (..),
    Consumer (..),
    Keys (..),
    Position (..),
    PresentedAttestation (..),
    Refusal (..),
    Requirement (..),
    attestationData,
    attestationDomain,
    attestationName,
    fresh,
    livePosition,
 )
import Cardano.KERI.AID.Freshness.Mint (MintRedeemer (..), MintRefusal, UpperBound (..), chainName, mintVerdict)
import Cardano.KERI.AID.Freshness.Mint qualified as Mint
import Cardano.KERI.AID.Freshness.Reply (AssembleError (..), CodecError (..))
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts (..), RegistryTerms (..), deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt,
    Observation (..),
    RegistryRuntime (..),
    SubmitError,
    ValidityEnd (..),
    failureOfAttempt,
    feeOf,
    nodeFailure,
    transactBudgeted,
    transactPlain,
    tryNode,
    txInOfReference,
 )
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..))
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingExpired)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (
    AttestationContext (..),
    AttestationError (BuildRefused, CheckpointNotRead),
    AttestationPolicy (..),
    OutputReader,
    attestationHeld,
    burnQuantitiesUntil,
    contextOfDeployment,
    deriveFreshnessPolicy,
    findCheckpoint,
    mintAttestation,
    mintRequest,
    observedOutputOf,
    unitsOf,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Attestation qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Balance (tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (publishReferenceScript)
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    RegistryDeployment,
    RegistryTransactionError (..),
    ValidityPlan (..),
    checkpointAddress,
    scriptOfProgram,
    seedOf,
 )
import Cardano.KERI.Deployment.Script (Blueprint, ScriptArtifact (..), scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, getMinCoinTxOut, mkBasicTxOut, referenceScriptTxOutL, valueTxOutL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, Script, hashScript)
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..), unTxId)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Monad (guard, when)
import Control.Monad.Trans.Class (lift)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.Bifunctor (first)
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Set qualified as Set
import Data.Text qualified as T
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))
import Singular.Registry.LedgerProvider (OutputQuery (..), ReadFailure (..))
import Singular.State.Assemble (inlineDatumOf)

-- | What a publication is given: the blueprint the policy is read from, the registry whose two constants it is applied to, and the paying address.
data PublishRequest = PublishRequest
    { publishBlueprint :: !Blueprint
    , publishDeployment :: !RegistryDeployment
    , publishPayer :: !Addr
    }

-- | A publication that was handed over: the policy, the transaction and the output that carries the script, and the record that names it.
data Published = Published
    { publishedPolicy :: !ByteString
    , publishedTransaction :: !TxId
    , publishedReference :: !TxIn
    , publishedProgramBytes :: !Integer
    , publishedFee :: !Integer
    , publishedRecord :: !AttestationPolicyRecord
    }
    deriving stock (Eq, Show)

-- | Why a command stopped before anything was built, each by name.
data AttestationRefusal
    = -- | the blueprint does not give the policy applied to the registry's constants
      PolicyNotDerived !String
    | -- | the node shows no slot the transaction could be valid until
      NoValidityWindow
    | -- | the transaction built, which this run settled or staged, has no output that carries the script
      NoReferenceOutput !TxId
    | -- | the record names the policy of other constants than the registry's: the recorded hash and the derived one
      RecordOfAnotherPolicy !ByteString !ByteString
    | -- | the record was written for another network: its discriminator and the node's
      RecordOfAnotherNetwork !Integer !Integer
    | -- | the output the record names is not on the chain
      ReferenceNotOnChain !TxIn
    | -- | the output the record names holds another script than the policy
      ReferenceHoldsAnotherScript !TxIn
    | -- | the checkpoint of the identifier could not be found, or is not a live checkpoint
      CheckpointRefused !AttestationError
    | -- | the replies are not replies the policy can be asked about
      BuilderRefused !AttestationError
    | -- | the policy would refuse the replies, with the Lean's clause
      PolicyRefused !MintRefusal
    | -- | the payer holds no unit of this name
      NothingHeld !ByteString
    deriving stock (Eq, Show)

data AttestationFailure
    = AttestationRefused !AttestationRefusal
    | AttestationTransaction !SubmitError
    deriving stock (Eq, Show)

renderAttestationRefusal :: AttestationRefusal -> String
renderAttestationRefusal = \case
    PolicyNotDerived why -> "policy-not-derived: " <> why
    NoValidityWindow -> "no-validity-window: the interval from the tip is too short to build a publication"
    NoReferenceOutput txId -> "no-reference-output: the publication " <> showTxId txId <> " carries the policy's script in no output"
    RecordOfAnotherPolicy recorded derived -> "attestation-reference-of-another-policy: the record names " <> hexText recorded <> " where the registry's constants give " <> hexText derived
    RecordOfAnotherNetwork recorded node -> "attestation-reference-of-another-network: the record was written for network " <> show recorded <> ", the node serves network " <> show node
    ReferenceNotOnChain ref -> "attestation-reference-missing: the output " <> showTxIn ref <> " the record names is not on the chain"
    ReferenceHoldsAnotherScript ref -> "attestation-reference-wrong-script: the output " <> showTxIn ref <> " does not carry the policy as its script"
    CheckpointRefused failure -> describeError failure
    BuilderRefused failure -> describeError failure
    PolicyRefused refusal -> describePolicyRefusal refusal
    NothingHeld name -> "nothing-held: the payer holds no unit of the attestation " <> hexText name
  where
    hexText = B8.unpack . convertToBase Base16
    showTxId txId = B8.unpack (convertToBase Base16 (hashToBytes (extractHash (unTxId txId))) :: ByteString)
    showTxIn (TxIn txId (TxIx ix)) = B8.unpack (convertToBase Base16 (hashToBytes (extractHash (unTxId txId))) :: ByteString) <> "#" <> show ix

{- | What a refusal of the builders says: the model's name where the model names it (the clauses of the Lean mint, and the checkpoint state that is none), and a plain
sentence of what was found, never a constructor of the implementation.
-}
describeError :: AttestationError -> String
describeError = \case
    Tx.ReplyStreamRefused codec -> "malformed: " <> describeCodec codec
    Tx.RepliesRefused assembled -> case assembled of
        NoRepliesToAssemble -> "noReplies: the file holds no reply of a witness"
        SameWitnessTwice -> "duplicateWitness: a witness answered twice; one reply of each witness is minted"
        WitnessNotListed -> "unlistedWitness: a reply is signed by a witness the checkpoint does not list"
        RepliesDisagree -> "disagreeingReplies: the replies do not state the same key state"
        UnreadableReply codec -> "malformed: " <> describeCodec codec
    Tx.RepliesAreOfAnotherIdentifier -> "replies-of-another-identifier: the replies state another identifier than the one asked for"
    Tx.CheckpointNotRead failure -> "checkpoint-not-read: " <> describeReadFailure failure
    Tx.NoCheckpointHolder -> "notCheckpointState: no output of this registry holds the identifier's representative asset"
    Tx.SeveralCheckpointHolders n -> "checkpoint-ambiguous: " <> show n <> " outputs hold the identifier's representative asset and none is chosen"
    Tx.CheckpointIsNotLive -> "notCheckpointState: the output that holds the identifier's representative asset is not a live checkpoint"
    Tx.MintRefused refusal -> describePolicyRefusal refusal
    Tx.NoNameToBurn -> "no-name-to-burn: no attestation was named"
    Tx.NothingHeldToBurn name -> "nothing-held: the outputs given hold no unit of the attestation " <> B8.unpack (convertToBase Base16 name)
    Tx.BuildRefused refusal -> "build-refused: " <> show refusal

-- | The clauses of the model's mint, by their names, each with what it means for the file.
describePolicyRefusal :: MintRefusal -> String
describePolicyRefusal refusal =
    chainName refusal <> ": " <> case refusal of
        Mint.ExpiredValidity -> "the transaction has no finite last valid instant"
        Mint.NoReplies -> "no reply is held"
        Mint.ReplyNotHeld -> "a reply's signature does not verify under its witness's key"
        Mint.DuplicateWitness -> "a witness answered twice; one reply of each witness is minted"
        Mint.NotCheckpointState -> "the replies state a key state other than the checkpoint's"
        Mint.UnlistedWitness -> "a reply is signed by a witness the checkpoint does not list"
        Mint.FutureDated -> "a reply is dated after the last instant the transaction is valid"
        Mint.MalformedReply -> "a reply or a date is not in keripy's fixed form"

describeCodec :: CodecError -> String
describeCodec = \case
    BadVersionString -> "the stream does not start with a keripy JSON version string"
    TruncatedBody -> "a reply's body is longer than what is left of the stream"
    TruncatedReceipt -> "a reply's receipt is cut short"
    BadReceiptCounter -> "what follows a reply is not one non-transferable receipt couple"
    BadVerfer -> "a witness's key is not a qualified non-transferable Ed25519 key"
    BadSignature -> "a signature is not a qualified Ed25519 signature"
    NotKeripyLayout -> "a reply is not the layout keripy writes for a key-state reply"

describeReadFailure :: ReadFailure -> String
describeReadFailure = \case
    ReleasedSession _ -> "the provider's session was released"
    MissingOutput ref -> "the provider does not show the output " <> showRef ref
    ConflictingOutput ref -> "the provider shows two outputs for " <> showRef ref
    BackendReadFailure why -> T.unpack why
    ProviderUnavailable _ -> "the provider could not be read"
    NetworkTimeRefusal _ -> "the network time could not be read"
  where
    showRef (TxIn txId (TxIx ix)) = B8.unpack (convertToBase Base16 (hashToBytes (extractHash (unTxId txId))) :: ByteString) <> "#" <> show ix

{- | Publish the attestation policy applied to a registry's two constants as the reference script of an output of the payer, in one transaction. The record
names the output: it is the one the transaction built that carries the script, found in the transaction and not assumed.
-}
publishPolicy :: RegistryRuntime -> (Attempt -> IO ()) -> PublishRequest -> IO (Either AttestationFailure Published)
publishPolicy rt onAttempt request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (publishing attemptRef)
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (AttestationTransaction (failureOfAttempt rt attempt failure)))
  where
    publishing attemptRef = runExceptT $ do
        artifact <-
            either (throwE . AttestationRefused . PolicyNotDerived) pure $
                deriveFreshnessPolicy (publishBlueprint request) (contextOfDeployment (publishDeployment request))
        let script = scriptOfProgram (artifactProgram artifact)
        -- a publication whose window closed is built again from the tip, with a window of its own
        signed <-
            ExceptT . rebuildingExpired rt "publication" $ \rt' -> runExceptT $ do
                end <-
                    reading rt' (rtValidityEnd rt') >>= \case
                        EndNotSet -> pure Nothing
                        EndAt slot -> pure (Just slot)
                        NoUsableWindow -> throwE (AttestationRefused NoValidityWindow)
                withExceptT AttestationTransaction . ExceptT $
                    transactPlain rt' (publishPayer request) (\attempt -> writeIORef attemptRef (Just attempt) >> onAttempt attempt) $ \params payer ->
                        publishReferenceScript end params payer (Coin (minimumHolding params (publishPayer request) script)) script
        let outputs = toList (signed ^. bodyTxL . outputsTxBodyL)
            index = [ix | (ix, out) <- zip [0 ..] outputs, out ^. referenceScriptTxOutL /= SNothing]
        ix <- case index of
            [one] -> pure one
            _ -> throwE (AttestationRefused (NoReferenceOutput (transactionId signed)))
        let txId = transactionId signed
            policy = scriptHashBytes (artifactScriptHash artifact)
            bytes = toInteger (SBS.length (artifactProgram artifact))
            record =
                AttestationPolicyRecord
                    { attestationNetwork = case rtNetwork rt of Testnet -> 0; Mainnet -> 1
                    , attestationPolicy = policy
                    , attestationReference = OutputReference (txIdBytes txId) ix
                    , attestationProgramBytes = bytes
                    }
        pure
            Published
                { publishedPolicy = policy
                , publishedTransaction = txId
                , publishedReference = TxIn txId (TxIx (fromInteger ix))
                , publishedProgramBytes = bytes
                , publishedFee = feeOf signed
                , publishedRecord = record
                }

-- | The bytes of a transaction's id.
txIdBytes :: TxId -> ByteString
txIdBytes = hashToBytes . extractHash . unTxId

-- | The least lovelace the ledger lets an output that carries this script hold: its minimum, found again for the size the minimum itself makes it.
minimumHolding :: PParams ConwayEra -> Addr -> Script ConwayEra -> Integer
minimumHolding params address script = settleAt (settleAt (settleAt 0))
  where
    holder = mkBasicTxOut address (inject (Coin 0)) & referenceScriptTxOutL .~ SJust script :: TxOut ConwayEra
    settleAt coin =
        let Coin least = getMinCoinTxOut params (holder & coinTxOutL .~ Coin coin)
         in max coin least

-- ---------------------------------------------------------------------
-- What the commands that spend and read share
-- ---------------------------------------------------------------------

{- | The policy of the registry's constants and the output that carries its script on the chain: the record the publication wrote is checked against both, so a
record of another policy, another network or an output that is gone is refused by name before anything is built.
-}

-- | The constants of the registry, and the policy applied to them with the output that carries its script.
data Prepared = Prepared !AttestationContext !AttestationPolicy

prepare ::
    RegistryRuntime ->
    Blueprint ->
    RegistryDeployment ->
    AttestationPolicyRecord ->
    ExceptT AttestationFailure IO Prepared
prepare rt blueprint deployment record = do
    let context = contextOfDeployment deployment
    artifact <- either (throwE . AttestationRefused . PolicyNotDerived) pure (deriveFreshnessPolicy blueprint context)
    let derived = scriptHashBytes (artifactScriptHash artifact)
        network = case rtNetwork rt of Testnet -> 0; Mainnet -> 1
        reference = txInOfOutput (attestationReference record)
    when (attestationPolicy record /= derived) $
        throwE (AttestationRefused (RecordOfAnotherPolicy (attestationPolicy record) derived))
    when (attestationNetwork record /= network) $
        throwE (AttestationRefused (RecordOfAnotherNetwork (attestationNetwork record) network))
    found <- reading rt (rtOutputs rt (Set.singleton reference))
    out <- maybe (throwE (AttestationRefused (ReferenceNotOnChain reference))) pure (Map.lookup reference found)
    case out ^. referenceScriptTxOutL of
        SJust script | hashScript script == artifactScriptHash artifact -> pure ()
        _ -> throwE (AttestationRefused (ReferenceHoldsAnotherScript reference))
    pure (Prepared context (AttestationPolicy artifact (Just (reference, out))))

reading :: RegistryRuntime -> IO a -> ExceptT AttestationFailure IO a
reading rt action = withExceptT (AttestationTransaction . nodeFailure rt) (ExceptT (tryNode action))

-- | The output reference as the ledger's input.
txInOfOutput :: OutputReference -> TxIn
txInOfOutput = txInOfReference

-- | A validity plan from the tip and the end the node allows: the lower bound is the tip's slot, the upper the node's, converted by the slot's length.
validityFrom :: RegistryRuntime -> ExceptT AttestationFailure IO ValidityPlan
validityFrom rt = do
    observed <- reading rt (rtObserve rt)
    end <- reading rt (rtValidityEnd rt)
    case end of
        EndAt slot
            | slot > obsTipSlot observed ->
                pure
                    ValidityPlan
                        { lowerSlot = obsTipSlot observed
                        , upperSlot = slot
                        , lowerPosixMs = obsTipStartMs observed
                        , upperPosixMs = obsTipStartMs observed + toInteger (unSlotNo slot - unSlotNo (obsTipSlot observed)) * obsSlotLengthMs observed
                        }
        _ -> throwE (AttestationRefused NoValidityWindow)

-- | The checkpoint output of an identifier among the outputs at the registry's checkpoint address: the one that holds one unit of its representative asset.
checkpointOf :: RegistryRuntime -> RegistryDeployment -> AttestationContext -> ByteString -> ExceptT AttestationFailure IO (TxIn, TxOut ConwayEra)
checkpointOf rt deployment context aid = do
    held <- reading rt (rtUtxosAt rt (checkpointAddress deployment))
    let reader = \case
            HoldingAsset (policy, name) -> pure (Right [holder | holder@(_, out) <- held, holds policy name out])
            _ -> pure (Left (BackendReadFailure "the commands read the representative asset only"))
    found <- lift (findCheckpoint reader context (seedOf deployment) aid)
    either (throwE . AttestationRefused . CheckpointRefused) pure found
  where
    holds policy (AssetName name) out =
        let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
         in (Map.lookup policy assets >>= Map.lookup (AssetName name)) == Just 1

-- ---------------------------------------------------------------------
-- Mint
-- ---------------------------------------------------------------------

-- | What a mint is given: the registry, the record of the publication, the identifier and the keripy CESR stream of its witnesses' replies.
data MintRequest = MintRequest
    { mintBlueprint :: !Blueprint
    , mintDeployment :: !RegistryDeployment
    , mintRecord :: !AttestationPolicyRecord
    , mintAid :: !ByteString
    , mintReplies :: !ByteString
    , mintPayer :: !Addr
    }

-- | An attestation minted: its token, the output that holds it and what it attests.
data Minted = Minted
    { mintedName :: !ByteString
    , mintedTransaction :: !TxId
    , mintedOutput :: !TxIn
    , mintedFee :: !Integer
    , mintedFacts :: !PresentedAttestation
    , mintedReplies :: !Int
    , mintedUpperMs :: !Integer
    }
    deriving stock (Eq, Show)

{- | Mint the attestation of a stream of replies: the replies are read, the checkpoint found at the registry's checkpoint address, and the replies judged at the last
valid instant with the Haskell counterpart of the policy before anything is built, so a refusal carries the Lean's clause and nothing is spent.
-}
mintFromReplies :: RegistryRuntime -> (Attempt -> IO ()) -> MintRequest -> IO (Either AttestationFailure Minted)
mintFromReplies rt onAttempt request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (runExceptT (minting attemptRef))
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (AttestationTransaction (failureOfAttempt rt attempt failure)))
  where
    minting attemptRef = do
        Prepared context policy <- prepare rt (mintBlueprint request) (mintDeployment request) (mintRecord request)
        checkpoint <- checkpointOf rt (mintDeployment request) context (mintAid request)
        redeemer <- either (throwE . AttestationRefused . BuilderRefused) pure (mintRequest (seedOf (mintDeployment request)) (mintAid request) (snd checkpoint) (mintReplies request))
        -- a mint whose window closed is built again from the tip, with a window and a verdict of its own
        (plan, facts, signed) <-
            ExceptT . rebuildingExpired rt "mint" $ \rt' -> runExceptT $ do
                plan <- validityFrom rt'
                facts <-
                    either (throwE . AttestationRefused . PolicyRefused) pure $
                        mintVerdict (acStatePolicy context) (acApplicationPolicy context) redeemer [observedOutputOf (snd checkpoint)] (Just (UpperBound (upperPosixMs plan) False))
                signed <-
                    withExceptT AttestationTransaction . ExceptT $
                        transactBudgeted rt' (mintPayer request) (\attempt -> writeIORef attemptRef (Just attempt) >> onAttempt attempt) $ \params payer budgets ->
                            first builderError (mintAttestation params context policy payer checkpoint redeemer plan budgets)
                pure (plan, facts, signed)
        let txId = transactionId signed
        pure
            Minted
                { mintedName = attestationName facts
                , mintedTransaction = txId
                , mintedOutput = TxIn txId (TxIx 0)
                , mintedFee = feeOf signed
                , mintedFacts = facts
                , mintedReplies = length (rdReplies redeemer)
                , mintedUpperMs = upperPosixMs plan
                }

-- | A builder's error as the transaction layer's: the builder's own refusals are made before it is called, so what remains is how the transaction could not be built.
builderError :: AttestationError -> RegistryTransactionError
builderError = \case
    BuildRefused refusal -> refusal
    other -> BalanceRefused (show other)

-- ---------------------------------------------------------------------
-- Read
-- ---------------------------------------------------------------------

-- | An attestation the chain holds for a checkpoint, as the commands report it.
data Reported = Reported
    { reportedName :: !ByteString
    , reportedOutput :: !TxIn
    , reportedFacts :: !PresentedAttestation
    , reportedAgeMs :: !Integer
    , reportedNamesState :: !Bool
    }
    deriving stock (Eq, Show)

-- | What a read finds: the checkpoint and the attestations of it under the policy, by the name they carry.
data Observed = Observed
    { observedCheckpoint :: !TxIn
    , observedSequence :: !Integer
    , observedReports :: ![Reported]
    }
    deriving stock (Eq, Show)

{- | The facts record the datum of an attestation token holds, as a consumer reads it: nothing is decoded that does not encode back to the same Data, so a datum
that is not the record (the datum carries no authority, D17) is no attestation.
-}
factsOfDatum :: Data -> Maybe PresentedAttestation
factsOfDatum datum = do
    presented <- case datum of
        Constr 0 [B domain, B registry, B aid, I s, B d, I ee, keys, nexts, I attestedAt, I count]
            | domain == attestationDomain -> do
                k <- keysOf keys
                n <- keysOf nexts
                pure (PresentedAttestation registry aid (Attestation s d ee k n attestedAt count))
        _ -> Nothing
    if attestationData presented == datum then Just presented else Nothing
  where
    keysOf = \case
        Constr 0 [List digests, threshold] -> do
            ds <- traverse (\case B b -> Just b; _ -> Nothing) digests
            pure (Keys ds threshold)
        _ -> Nothing

{- | The attestations of an identifier's checkpoint: every output that holds a token of the policy whose datum is the facts record that hashes to the token's name,
for this registry and this identifier, with its age at the time given and whether it names the checkpoint's current state. The last is the consumer library's
check with no requirement of count or age, so an attestation is refused for naming another state and for nothing else: the library's own verdict, and no second
reading of it.
-}
readAttestations ::
    (Monad m) =>
    OutputReader m ->
    -- | the time now, in POSIX milliseconds
    m Integer ->
    AttestationContext ->
    OutputReference ->
    -- | the identifier as signed
    ByteString ->
    -- | the attestation policy's hash
    ByteString ->
    m (Either AttestationRefusal Observed)
readAttestations reader nowMs context seed aid policy = do
    checkpoint <- findCheckpoint reader context seed aid
    case checkpoint of
        Left failure -> pure (Left (CheckpointRefused failure))
        Right (checkpointIn, checkpointOut) -> do
            answer <- reader (HoldingPolicy (PolicyID (ScriptHash policyHash)))
            now <- nowMs
            pure $ case answer of
                Left failure -> Left (CheckpointRefused (CheckpointNotRead failure))
                Right outputs ->
                    Right
                        Observed
                            { observedCheckpoint = checkpointIn
                            , observedSequence = maybe 0 psSn (inlineDatumOf checkpointOut >>= livePosition)
                            , observedReports =
                                [ report
                                | (ref, out) <- outputs
                                , Just report <- [reportOf now checkpointOut ref out]
                                ]
                            }
  where
    policyHash = fromMaybe (error "the policy of the record is a script hash") (hashFromBytes policy)
    registry = stateTokenName seed (acApplicationPolicy context)
    consumer = Consumer policy registry
    reportOf now checkpointOut ref out = do
        -- the token of the facts' name is the output's to hold: the library's check below refuses an output that does not hold it
        datum <- inlineDatumOf out
        facts <- factsOfDatum datum
        guard (paRegistry facts == registry && paAid facts == aid)
        checkpointDatum <- inlineDatumOf checkpointOut
        let verdict = fresh consumer (Just (Requirement 0 (2 ^ (62 :: Int)))) Establishment now (Just facts) checkpointDatum [observedOutputOf out]
        namesState <- case verdict of
            Right () -> Just True
            Left NotCheckpointState -> Just False
            Left _ -> Nothing
        pure Reported{reportedName = attestationName facts, reportedOutput = ref, reportedFacts = facts, reportedAgeMs = max 0 (now - atAttestedAt (paAttestation facts)), reportedNamesState = namesState}

-- ---------------------------------------------------------------------
-- Burn
-- ---------------------------------------------------------------------

-- | What a burn is given: the record of the publication, the name of the token and the paying address, which is where the token is held.
data BurnRequest = BurnRequest
    { burnBlueprint :: !Blueprint
    , burnDeployment :: !RegistryDeployment
    , burnRecord :: !AttestationPolicyRecord
    , burnName :: !ByteString
    , burnPayer :: !Addr
    }

data Burnt = Burnt
    { burntTransaction :: !TxId
    , burntFee :: !Integer
    }
    deriving stock (Eq, Show)

{- | Burn one unit of an attestation the payer holds, as the model's burn action removes one token: one output of the payer that holds the unit is spent, one unit is
burnt and whatever else the output holds returns to the payer. Burning more is more burns. A unit the payer does not hold is refused by
name before anything is built; whether the ledger would refuse it is the ledger's.
-}
burnHeld :: RegistryRuntime -> (Attempt -> IO ()) -> BurnRequest -> IO (Either AttestationFailure Burnt)
burnHeld rt onAttempt request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (runExceptT (burning attemptRef))
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (AttestationTransaction (failureOfAttempt rt attempt failure)))
  where
    burning attemptRef = do
        Prepared _ policy <- prepare rt (burnBlueprint request) (burnDeployment request) (burnRecord request)
        -- a burn whose window closed is built again from the tip, with a window of its own, from the wallet as it then is
        signed <-
            ExceptT . rebuildingExpired rt "burn" $ \rt' -> runExceptT $ do
                end <-
                    reading rt' (rtValidityEnd rt') >>= \case
                        EndNotSet -> pure Nothing
                        EndAt slot -> pure (Just slot)
                        NoUsableWindow -> throwE (AttestationRefused NoValidityWindow)
                wallet <- reading rt' (rtUtxosAt rt' (burnPayer request))
                let held = [holder | holder@(_, out) <- wallet, burnName request `elem` attestationHeld policy out]
                when (null held) $ throwE (AttestationRefused (NothingHeld (burnName request)))
                let chosen = take 1 held
                    policyId = PolicyID (artifactScriptHash (policyArtifact policy))
                withExceptT AttestationTransaction . ExceptT $
                    transactBudgeted rt' (burnPayer request) (\attempt -> writeIORef attemptRef (Just attempt) >> onAttempt attempt) $ \params payer budgets ->
                        first builderError (burnQuantitiesUntil end params policy payer chosen (continuingAfter policyId (burnName request) chosen) [(burnName request, 1)] budgets)
        pure Burnt{burntTransaction = transactionId signed, burntFee = feeOf signed}

{- | What the outputs hold of the policy after one unit of the name is burnt, as outputs of the same address that keep the same datum: an attestation that is still held
keeps the record of its facts, which is how a reader finds it. An output that holds nothing of the policy afterwards is not paid back.
-}
continuingAfter :: PolicyID -> ByteString -> [(TxIn, TxOut ConwayEra)] -> [TxOut ConwayEra]
continuingAfter policy name held =
    [ remaining
    | (_, out) <- held
    , let MaryValue coin assets = out ^. valueTxOutL
          remaining = out & valueTxOutL .~ MaryValue coin (assets <> tokenValue policy name (-1))
    , not (null (unitsOf policy remaining))
    ]

{- | The freshness attestation policy of the registries @ckeri registry deploy@ creates, which is the id a consumer hard-codes.

The command always creates a protected registry (a number of equivocators is bounded), so its application policy is the one built on the witnessed booking
attestation, and the freshness policy is applied to that application policy and to the state script. The policy does not depend on the number, only on there being
one, nor on the registry's seed: the derivation is made for two numbers and two seeds and stops unless the policies are the same. The terms given supply the amounts
and the release's constants; the bound they carry is replaced.

This is the one place the page of identities and the journeys take the policy from, so that a drift between what the page publishes and what the command creates
fails a check instead of reaching an integrator.
-}
deployedFreshnessPolicy :: RegistryTerms -> Blueprint -> Either String ScriptArtifact
deployedFreshnessPolicy terms blueprint = do
    one <- policyFor 1 (OutputReference (BS.replicate 32 0) 0)
    other <- policyFor 3 (OutputReference (BS.replicate 32 1) 1)
    when (hashOf one /= hashOf other) $
        Left "the freshness attestation policy depends on the registry's seed or on its number of equivocators"
    pure one
  where
    hashOf = scriptHashBytes . artifactScriptHash
    policyFor equivocators seed = do
        registry <- deriveAttestedRegistryScripts terms{registryMaxEquivocators = Just equivocators} seed blueprint
        let scripts = attestedScripts registry
        deriveFreshnessPolicy blueprint (AttestationContext (scriptsStateHash scripts) (hashOf (scriptsApplication scripts)))
