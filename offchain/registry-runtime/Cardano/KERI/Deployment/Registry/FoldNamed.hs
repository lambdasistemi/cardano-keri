{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.FoldNamed
Description : Fold the named, or the discovered, booked registrations with public Singular's fold

The folder names the booked requests or, naming none, leaves Singular's discovery to find them on the chain from the registry's state token (the provider returns the unspent outputs that carry the application's approval policy; docs/design/registry-as-mpfs.md, "Technical premise: discovery of booked requests"); everything else is public. The registry's state is
rebuilt from the public history of its state token, the requests are read and authenticated
from their public outputs, the batch, its validity window from the provider's tip and its
balance are public Singular's, and the application is "Cardano.KERI.Deployment.Registry.Application".
This module only joins them to what the registry commands already do after a transaction is
built: sign it, hand it over once, observe it settle, and say how far it got.
-}
module Cardano.KERI.Deployment.Registry.FoldNamed (
    NamedFoldInput (..),
    FoldedRequest (..),
    NamedFoldDone (..),
    NamedFoldStop (..),
    foldNamed,
    attemptKeriFold,
    refusedStop,
) where

import Cardano.KERI.AID.Release (ReleaseIdentity)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Application (keriApplication)
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    Loaded (..),
    Refusal,
    RegistryRuntime,
    SubmitError,
    loadDeployment,
    transactBuilt,
    tryNode,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.SessionReads (acquireSaying, failureWords, providerOutage)
import Control.Exception (throwIO, toException)

import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), RegistryReferences (..), singularIdentity)
import Cardano.KERI.Deployment.Script (Blueprint)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.IORef (newIORef, readIORef, writeIORef)
import Data.Word (Word32)
import Singular.CLI.Steps (renderRefusal)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (LedgerProvider, Session)
import Singular.Registry.TxBuilder.Internal (scriptFromBytes)
import Singular.State.Fold (
    FoldFailure (..),
    FoldResult (..),
    PendingRequest (..),
    Request (..),
    SkipReason (..),
    SkippedHolder (..),
    attemptFold,
    requestKey,
 )
import Singular.State.Refusal qualified as Singular (Refusal (NothingToFold))
import Singular.State.Script (ScriptSource (..), StateScript (..))

-- | What the fold is given: the registry's files, the requests it is told to fold and the paying address.
data NamedFoldInput = NamedFoldInput
    { namedBlueprint :: !Blueprint
    , namedIdentity :: !ReleaseIdentity
    , namedRecord :: !ReferenceRecord
    , namedPending :: ![TxIn]
    -- ^ the booked requests to fold, each named by the output that holds it: Singular folds exactly these. None named: Singular discovers the requests on the chain and folds the greatest batch that fits
    , namedPayer :: !Addr
    }

-- | A request the batch folded, as it was read from the public output.
data FoldedRequest = FoldedRequest
    { foldedRef :: !TxIn
    , foldedKeyBytes :: !ByteString
    , foldedKind :: !String
    }
    deriving stock (Eq, Show)

-- | A fold that settled, with what Singular reports of the batch.
data NamedFoldDone = NamedFoldDone
    { doneTransaction :: !ConwayTx
    , doneFolded :: ![FoldedRequest]
    , doneSkipped :: ![(TxIn, String)]
    -- ^ every holder the fold left unspent, with Singular's reason
    , doneLeft :: !Int
    }

-- | Why the fold stopped, before or after it spent anything.
data NamedFoldStop
    = -- | the registry's files do not name a registry this command can fold into
      NamedFilesRefused !Refusal
    | -- | a read of the provider failed
      NamedReadFailed !String
    | -- | the chain could not be read as one session
      NamedNotAcquired !String
    | -- | the provider could not be reached, or failed at its backend, on a read or on the acquisition of the session
      NamedProviderDown !String
    | -- | Singular's fold refused: its reason, and what it had observed of the other holders and the foldable requests left
      NamedFoldRefused !String !(Maybe ([(TxIn, String)], Int))
    | -- | the transaction was built; this is how far it got
      NamedTransaction !SubmitError !(Maybe Attempt)

{- | Fold the named requests: replay, discover and build through Singular, then sign, hand over once
and observe. The attempt callback is told of every step of the handoff, as the other commands' are.
-}
foldNamed ::
    LedgerProvider NoWitness IO ->
    Word32 ->
    RegistryRuntime ->
    (Attempt -> IO ()) ->
    NamedFoldInput ->
    IO (Either NamedFoldStop NamedFoldDone)
foldNamed provider magic runtime onAttempt input =
    tryNode (loadDeployment runtime (namedBlueprint input) (namedIdentity input) (namedRecord input)) >>= \case
        Left failure -> pure (Left (readFailed failure))
        Right (Left refusal) -> pure (Left (NamedFilesRefused refusal))
        Right (Right loaded) -> built loaded
  where
    -- a read that failed: the provider that cannot be used is told apart from every other failure of the read
    readFailed failure
        | Just said <- providerOutage failure = NamedProviderDown said
        | otherwise = NamedReadFailed (failureWords failure)

    built loaded = do
        let deployment = loadedDeployment loaded
            references = loadedReferences loaded
        outcome <-
            tryNode . latestSessionOf provider magic $ \session ->
                attemptKeriFold session deployment references (namedPending input) (namedPayer input)
        case outcome of
            Left failure -> pure (Left (readFailed failure))
            Right (Left failure)
                | Just said <- providerOutage (toException failure) -> pure (Left (NamedProviderDown said))
                | otherwise -> pure (Left (NamedNotAcquired (acquireSaying failure)))
            Right (Right (Left refusal)) ->
                pure (Left (refusedStop refusal))
            Right (Right (Right result)) -> do
                last' <- newIORef Nothing
                -- a stop of the write path is its own, and 'tryNode' lets it out as itself: a wait that gave up then ends the fold as it ends every other write
                settled <- tryNode (transactBuilt runtime (\attempt -> writeIORef last' (Just attempt) >> onAttempt attempt) (foldTransaction result)) >>= either throwIO pure
                case settled of
                    Left failure -> Left . NamedTransaction failure <$> readIORef last'
                    Right signed ->
                        pure . Right $
                            NamedFoldDone
                                { doneTransaction = signed
                                , doneFolded = map folded (foldSelected result)
                                , doneSkipped = [(skippedRef h, show (skippedReason h)) | h <- foldSkipped result]
                                , doneLeft = foldLeft result
                                }

{- | Singular's fold with the KERI application over a session: the one place the registry's state script, its identity and its application
are joined to 'attemptFold'. The named requests are folded; none named, Singular discovers them. 'foldNamed' runs it over the node's session, and a
spec runs it over one of its own.
-}
attemptKeriFold ::
    Session NoWitness IO ->
    RegistryDeployment ->
    RegistryReferences ->
    [TxIn] ->
    Addr ->
    IO (Either FoldFailure FoldResult)
attemptKeriFold session deployment references requests payer =
    attemptFold session stateScript (keriApplication deployment references) registry requests payer Nothing
  where
    stateScript =
        StateScript
            { ssScript = scriptFromBytes "the registry's state script" (scriptsStateProgram (deploymentScripts deployment))
            , ssSource = Referenced (fst (referenceState references))
            }
    registry = singularIdentity (scriptsRegistry (deploymentScripts deployment))

-- | A request the batch folded, as the fold reports it.
folded :: PendingRequest -> FoldedRequest
folded pending =
    FoldedRequest
        { foldedRef = pendingRef pending
        , foldedKeyBytes = requestKey (pendingRequest pending)
        , foldedKind = case pendingRequest pending of
            RegistrationRequest{} -> "registration"
            TerminationRequest{} -> "termination"
        }

{- | What Singular's refusal of a fold is as the command's stop: its reason, and every holder it left unspent with its reason and the foldable
requests it counted, when it had observed them. A fold of nothing (a discovery that completed and found no request to fold) is Singular's own
'NothingToFold' sentence, and is not a failed read of the provider, which is 'NamedReadFailed'; when the discovery did find requests and every one of them was
skipped for a reason of its own, the headline says that no request can be folded instead (Singular's sentence asks for a retry, which changes nothing for them),
and each skipped reference keeps its reason below it. Every other reason keeps the name the command has always printed for it, so what a folder who names its
requests is told does not change.
-}
refusedStop :: FoldFailure -> NamedFoldStop
refusedStop failure =
    NamedFoldRefused
        (reason (foldFailureReason failure))
        (fmap (first (map (\h -> (skippedRef h, show (skippedReason h))))) (foldFailureObserved failure))
  where
    reason Singular.NothingToFold
        | requestsFound > 0 =
            "no request can be folded: "
                <> show requestsFound
                <> (if requestsFound == 1 then " request was found and it is" else " requests were found and each is")
                <> " refused for the reason listed below"
        | otherwise = renderRefusal Singular.NothingToFold
    reason other = show other
    -- the holders the discovery skipped that are requests of this registry or its application, as opposed to outputs that are not requests at all
    requestsFound = length [() | h <- maybe [] fst (foldFailureObserved failure), isRequest (skippedReason h)]
    isRequest = \case
        UnfoldableRequest _ -> True
        NotAcceptedByApplication -> True
        HeldAtKeyAddress -> False
        DecodedForAnotherRegistry -> False
