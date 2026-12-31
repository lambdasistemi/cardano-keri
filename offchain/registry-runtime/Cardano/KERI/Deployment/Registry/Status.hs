{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Status
Description : What the chain says of an identifier, read in one session

The producer of the evidence that 'readerStatus' decides from. The outputs that
hold the identifier's token are read once. One holder the reader recognises
decides alone; with none, the registry's history is replayed from the creation
of its state token and the leaf it holds for the identifier decides. A missing
token alone decides nothing.
-}
module Cardano.KERI.Deployment.Registry.Status (
    IdentifierStatus (..),
    Proof (..),
    Unanswered (..),
    readStatus,
) where

import Cardano.KERI.AID.Application (Credential (..))
import Cardano.KERI.AID.Consumer (
    CheckpointRecord (..),
    Context (..),
    DecodedCheckpoint (..),
    Environment (..),
    ObservedOutput (..),
    OutputDatum (..),
    decodeRecordedCheckpoint,
    representativeAsset,
 )
import Cardano.KERI.AID.Reader (
    Custody (..),
    Determined (..),
    RegistryLeaf (..),
    Status (..),
    readerStatus,
    registryAsset,
    requestShape,
 )
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Readback (Readback, checkpointAt)
import Cardano.KERI.Deployment.Registry.Replay (RegistryState (..), ReplayStop (..), replayRegistryState)
import Cardano.KERI.Deployment.Registry.SessionReads (historyWords, readWords)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (observedOutputOf)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment, activeTokenName, deploymentScripts, singularIdentity, statePolicyId)
import Cardano.Ledger.Api.Tx.Out (TxOut)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Mary.Value (AssetName (..))
import Cardano.Ledger.TxIn (TxId, TxIn)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Singular.Registry.Evidence (Evidenced (..), NoWitness)
import Singular.Registry.LedgerProvider (HistoryFailure (..), OutputQuery (..), ReadFailure (..), Session (..))
import Singular.Registry.TrieState (Incomplete (..), Mismatch (..), Missing (..), Parting (..), Staleness (..), TrieFailure (..), Undecodable (..))
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (decodeStateDatum)

-- | The answer about one identifier.
data IdentifierStatus
    = -- | A checkpoint that is not convicted holds the token: what it stores, its status, and what it records beside its live state.
      Checkpointed !Readback !Status !CheckpointRecord
    | -- | The convicted checkpoint holds the token: its output and the sequence number it was convicted at.
      Convicted !Status !TxIn !Integer
    | -- | The booked termination holds the token: the request output.
      TerminationBooked !Status !TxIn
    | -- | No output holds the token and the registry's whole history decides.
      Unheld !Status !Proof
    | -- | Nothing is decided.
      Unavailability !Unanswered !String

-- | The history a status without a holder rests on.
data Proof = Proof
    { proofGenesis :: !TxId
    , proofFolds :: !Int
    , proofOutput :: !TxIn
    , proofRoot :: !ByteString
    }

-- | Why nothing is decided.
data Unanswered
    = -- | no output holds the token, and the registry's history is not had whole
      HistoryNotWhole
    | -- | the provider refused the read of the holders
      HoldersNotRead
    | -- | what was read contradicts itself
      Contradiction
    deriving stock (Eq, Show)

-- | How a read that failed, or a stop of the replay, falls short of an answer.
data Shortfall
    = -- | the provider was not read
      NotRead !ReadFailure
    | -- | what was asked is not had
      NotHad
    | -- | what was read contradicts itself
      Contradicts

{- | What the status of an identifier whose token one recognised output holds is:
the one place where it is chosen.
-}
holderStatus :: Environment -> Context -> Custody -> Status
holderStatus environment context custody = readerStatus environment context (Determined custody True Nothing)

{- | The custody an output establishes for the context's identifier, with what a checkpoint records beside its live state and
the sequence number a convicted checkpoint states; 'Nothing' when it is no holder.
-}
recognise :: Context -> ObservedOutput -> Maybe (Custody, CheckpointRecord, Integer)
recognise context out = case decoded of
    Just (DecodedCheckpointLive{dcAid, dcSn}, record)
        | atCheckpoint && dcAid == cxAid context -> Just (checkpointCustody record, record, dcSn)
    Just (DecodedCheckpointConvicted{dcAid, dcSn}, NoRecord)
        | atCheckpoint && dcAid == cxAid context -> Just (CustodyCheckpointConvicted, NoRecord, dcSn)
    _
        | requestShape context out -> Just (CustodyTerminationRequest, NoRecord, 0)
        | otherwise -> Nothing
  where
    checkpointCustody = \case
        NoRecord -> CustodyCheckpointLive
        OpenClaim _ -> CustodyCheckpointClaimed
        SettledClaim _ -> CustodyCheckpointSuspended
    decoded = case ooDatum out of
        DatumInline bytes -> decodeRecordedCheckpoint bytes
        _ -> Nothing
    atCheckpoint =
        ooCredential out == cxCheckpointCredential context
            && sum [quantity | (policy, name, quantity) <- ooAssets out, (policy, name) == representativeAsset context] == 1

{- | Read what the chain says of an identifier in the registry of the identity, all in the one session. 'Left' is a read the provider did not
answer, which decides nothing and leaves nothing to print.
-}
readStatus ::
    ReleaseIdentity ->
    RegistryDeployment ->
    Session NoWitness IO ->
    -- | the identifier exactly as signed and booked
    ByteString ->
    IO (Either ReadFailure IdentifierStatus)
readStatus identity deployment session identifier =
    outputs session (HoldingAsset (asset (activeTokenName registry identifier))) >>= \case
        Left failure -> pure (unread HoldersNotRead "the read of the identifier's token" failure)
        Right Evidenced{value = []} -> fromHistory
        Right Evidenced{value = [holder]} -> held holder
        Right _ -> pure (Right (contradicted "more than one output holds the active token"))
  where
    registry = scriptsRegistry (deploymentScripts deployment)
    asset name = (statePolicyId deployment, AssetName (SBS.toShort name))
    credential = ScriptCredential (riCheckpointValidator identity)
    context =
        Context
            { cxNetwork = riNetwork identity
            , cxRelease = riRelease identity
            , cxSeed = riSeed identity
            , cxAid = identifier
            , cxCheckpointCredential = credential
            }
    environment = Environment (riNetwork identity) (Just (riRelease identity)) (Just credential)
    contradicted = Unavailability Contradiction

    -- a read of outputs that failed: nothing to say of a provider that was not read, and otherwise why nothing is decided
    unread :: Unanswered -> String -> ReadFailure -> Either ReadFailure IdentifierStatus
    unread notHad what failure = case readShortfall failure of
        NotRead unanswered -> Left unanswered
        NotHad -> Right (Unavailability notHad ("the provider refused " <> what <> ": " <> readWords failure))
        Contradicts -> Right (contradicted (what <> " contradicts itself: " <> readWords failure))

    held :: (TxIn, TxOut ConwayEra) -> IO (Either ReadFailure IdentifierStatus)
    held holder@(ref, out) = case recognise context (observedOutputOf out) of
        Nothing -> none
        Just (custody, record, sn) -> do
            let word = holderStatus environment context custody
            case custody of
                CustodyCheckpointConvicted -> pure (Right (Convicted word ref sn))
                CustodyTerminationRequest -> pure (Right (TerminationBooked word ref))
                -- the three forms of a checkpoint that is not convicted
                _ -> fmap (\readback -> Checkpointed readback word record) <$> checkpointAt deployment session identifier holder
      where
        none = pure (Right (contradicted "the output that holds the identifier's token is neither its checkpoint nor the request of its termination"))

    -- no output holds the token: the history of the registry's state says what the key is
    fromHistory :: IO (Either ReadFailure IdentifierStatus)
    fromHistory =
        outputs session (HoldingAsset (asset (snd (registryAsset context)))) >>= \case
            Left failure -> pure (unread HistoryNotWhole "the read of the registry's state" failure)
            Right Evidenced{value = [(ref, out)]}
                | Just root <- inlineDatumOf out >>= decodeStateDatum ->
                    either stopped (Right . decided) <$> replayRegistryState session (singularIdentity registry) ref root
            Right Evidenced{value = []} -> pure (Right (Unavailability HistoryNotWhole "the provider shows no output with the registry's state token"))
            Right _ -> pure (Right (contradicted "the registry's state is not one output that carries a root"))

    decided :: RegistryState -> IdentifierStatus
    decided state = case readerStatus environment context (Determined CustodyNoHolder True (Just leaf)) of
        -- the holders and the history are read one after the other, so a fold between the two shows the same
        ReadUnavailable -> contradicted "the registry's history holds this identifier active, and the provider shows no output with its token; a fold may have landed between the two reads; ask again"
        word -> Unheld word (Proof (replayGenesis state) (length (replayFolds state)) (replayOutput state) (replayRoot state))
      where
        leaf
            | identifier `elem` replayTerminal state = LeafTerminal
            | identifier `elem` replayActive state = LeafActive
            | otherwise = LeafUnknown

    stopped :: ReplayStop -> Either ReadFailure IdentifierStatus
    stopped (ReplayStop failure) = case shortfall failure of
        NotRead unanswered -> Left unanswered
        NotHad -> Right (Unavailability HistoryNotWhole ("the registry's history is not had whole (" <> stopWords failure <> ")"))
        Contradicts -> Right (contradicted ("the registry's history contradicts its state (" <> stopWords failure <> ")"))

-- | Why the replay stopped, in the words of @ckeri@; a text the provider's library wrote stays quoted.
stopWords :: TrieFailure -> String
stopWords = \case
    HistoryIncomplete _ _ incomplete -> case incomplete of
        MissingTransaction -> "a transaction of it is missing"
        ProviderHistoryFailure history -> historyWords history
        UnresolvedInput _ -> "an input of one of its transactions is not given"
        OutsideLineage -> "one of its transactions does not follow from the states before it"
        ConflictingResolution _ -> "two different outputs are given for one input"
        ConflictingCopies -> "two different transactions are given under one id"
        NoStateInput -> "one of its transactions holds the registry's token and spends no state"
        ForkedStateOutput _ -> "one state of the registry is spent twice"
    RootDoesNotChain _ _ parting -> case parting of
        RootsPart _ _ -> "the root rebuilt from it is not the root it records"
        UnreadableRoot _ -> "a root it records cannot be read"
    UndecodableRequest _ _ undecodable -> case undecodable of
        EdgeOutOfRange _ -> "a change asked for is not one the registry defines"
        _ -> "one of its transactions cannot be read as one of this registry"
    WrongRegistry _ _ mismatch -> case mismatch of
        SelectionNotState -> "it does not hold the output that holds the state now"
        CreateMint -> unfit
        SeedNotSpent -> unfit
        SeedName -> unfit
        CreateOutput -> unfit
        OtherRegistry _ -> "what is held is for another registry"
        UnknownRegistry -> "nothing is held for the registry"
    StaleState _ _ staleness -> case staleness of
        StaleRoot _ _ -> behind
        StaleOutput _ _ -> behind
        StaleSelection _ _ -> "the state asked for is not the one held"
        NoSelection -> "the state asked for was not selected in this session of the provider"
    MissingProof _ missing -> case missing of
        NoProofFor _ -> "no proof can be given for one of its keys"
        NoLocalTrie -> "no local trie is held for the registry"
  where
    unfit = "one of its transactions does not fit this registry"
    behind = "it does not end at the registry's present state"

-- | Every way an output read fails, and how it falls short: a new one does not compile until it is placed.
readShortfall :: ReadFailure -> Shortfall
readShortfall failure = case failure of
    ReleasedSession _ -> NotRead failure
    ProviderUnavailable _ -> NotRead failure
    BackendReadFailure _ -> NotRead failure
    MissingOutput _ -> NotHad
    NetworkTimeRefusal _ -> NotHad
    ConflictingOutput _ -> Contradicts

-- | Every way the walk of the state token's history fails, and how it falls short.
historyShortfall :: HistoryFailure -> Shortfall
historyShortfall = \case
    HistoryReadFailure failure -> readShortfall failure
    HistoryTransactionUnavailable _ -> NotHad
    HistoryWalkRefused _ -> NotHad
    HistoryMaterialMismatch _ _ -> Contradicts

-- | Every stop of the replay, and how it falls short of the registry's state.
shortfall :: TrieFailure -> Shortfall
shortfall = \case
    HistoryIncomplete _ _ incomplete -> case incomplete of
        MissingTransaction -> NotHad
        ProviderHistoryFailure history -> historyShortfall history
        UnresolvedInput _ -> NotHad
        OutsideLineage -> NotHad
        ConflictingResolution _ -> Contradicts
        ConflictingCopies -> Contradicts
        NoStateInput -> Contradicts
        ForkedStateOutput _ -> Contradicts
    RootDoesNotChain _ _ parting -> case parting of
        RootsPart _ _ -> Contradicts
        UnreadableRoot _ -> Contradicts
    UndecodableRequest _ _ undecodable -> case undecodable of
        UndecodableStateOutput -> Contradicts
        MissingRedeemer -> Contradicts
        NotModify -> Contradicts
        ActionCount _ _ -> Contradicts
        EdgeOutOfRange _ -> Contradicts
        UnreadableRecord _ -> Contradicts
    WrongRegistry _ _ mismatch -> case mismatch of
        -- the history does not hold the output that holds the state now
        SelectionNotState -> NotHad
        CreateMint -> Contradicts
        SeedNotSpent -> Contradicts
        SeedName -> Contradicts
        CreateOutput -> Contradicts
        OtherRegistry _ -> Contradicts
        UnknownRegistry -> Contradicts
    StaleState _ _ staleness -> case staleness of
        StaleRoot _ _ -> Contradicts
        StaleSelection _ _ -> Contradicts
        StaleOutput _ _ -> Contradicts
        NoSelection -> Contradicts
    MissingProof _ missing -> case missing of
        NoProofFor _ -> NotHad
        NoLocalTrie -> NotHad
