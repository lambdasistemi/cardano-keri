{-# LANGUAGE ApplicativeDo #-}
{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Fold
Description : @ckeri registry fold@ folds a booked request into the registry

The settings, the bodies and the rendering of @ckeri registry fold@.
-}
module Cardano.KERI.Deployment.Registry.Command.Fold (
    RegistryFoldSettings (..),
    runRegistryFold,
    runRegistryFoldWith,
    renderNamedStop,
) where

import Cardano.KERI.Deployment.Registry.Chain (
    Attempt (..),
    AttemptStatus (..),
    Boundary (..),
    SubmitError (..),
    feeOf,
 )
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    RegistryWriter,
    attemptRows,
    hex,
    loadPrimaryBlueprint,
    openSignerFor,
    orRefuse,
    parseRequestReference,
    phrase,
    productionResolver,
    productionWriter,
    renderRefusal,
    renderSubmitFailure,
    renderTxIn,
    resolveRegistryFor,
    zeroSpend,
 )
import Cardano.KERI.Deployment.Registry.FoldNamed (
    FoldedRequest (..),
    NamedFoldDone (..),
    NamedFoldInput (..),
    NamedFoldStop (..),
    foldNamed,
 )
import Cardano.KERI.Deployment.Registry.KeySource (refuseTakenBundleOf)
import Cardano.KERI.Deployment.Registry.Provider (
    inProviderWords,
    quotationKept,
 )
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, stopClass)
import Cardano.KERI.Deployment.TransactionRuntime (renderTransactionId, transactionId)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Data.Aeson (Value, object, toJSON, (.=))
import Data.Foldable (toList)
import Data.Text (Text)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.CLI.Failure (failWithFields)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.IO (hPutStrLn, stderr)

-- | Everything @ckeri registry fold@ is given: the booked requests it folds, named with @--pending@; none named, Singular discovers them on the chain.
data RegistryFoldSettings = RegistryFoldSettings
    { rfBlueprint :: !FilePath
    , rfProvider :: !ProviderSettings
    , rfSigner :: !Signer
    , rfConfirmTimeout :: !(Maybe Int)
    , rfTrace :: !TraceRequest
    , rfRegistry :: !Asset
    , rfPending :: ![Text]
    }
    deriving stock (Show, Eq)

{- | Fold the booked requests through Singular's write path, those named with @--pending@ or, when none is named, those Singular's discovery finds on the chain; the registry's state is rebuilt from the public history of
its state token and never supplied. The one output is Singular's receipt: the fold's transaction, its fee, the checkpoint outputs it delivered and
what it left.
-}
runRegistryFold :: RegistryFoldSettings -> IO ()
runRegistryFold = runRegistryFoldWith productionResolver productionWriter

-- | The fold command over the resolver and the write it is given: the packaged command is this with the production ones.
runRegistryFoldWith :: RegistryResolver -> RegistryWriter -> RegistryFoldSettings -> IO ()
runRegistryFoldWith resolver writer settings = finishCommand (rfTrace settings) "registry fold" $ \tracer -> do
    (opened, blueprint, identity, record, pendings) <- preflight $ do
        refuseTakenBundleOf (rfSigner settings)
        hPutStrLn stderr "ckeri: not for mainnet"
        pendings <- either refuse pure (traverse (parseRequestReference . T.unpack) (rfPending settings))
        opened <- openSignerFor "fold" (rfProvider settings) (rfSigner settings)
        primary <- loadPrimaryBlueprint (rfBlueprint settings) >>= orRefuse
        (identity, record) <- resolveRegistryFor tracer resolver "fold" (rfBlueprint settings) (rfProvider settings) primary (rfRegistry settings) >>= orRefuse
        pure (opened, primary, identity, record, pendings)
    writer tracer "registry fold" opened (rfProvider settings) (rfConfirmTimeout settings) (rfRegistry settings) $ \staged ledger runtime payer -> do
        outcome <-
            foldNamed
                ledger
                (providerMagic (rfProvider settings))
                runtime
                (\_ -> pure ())
                NamedFoldInput
                    { namedBlueprint = blueprint
                    , namedIdentity = identity
                    , namedRecord = record
                    , namedPending = pendings
                    , namedPayer = payer
                    }
        case outcome of
            Left stop -> failWithFields (namedStopClass staged stop) (unlines (renderNamedStop stop)) []
            Right done -> pure (namedDoneFields done)

{- | The class a fold that stopped ends in: node-unavailable when the provider was down and the fold had not been sent (a settled attempt of a run that is not staged
is a send), a client refusal otherwise.
-}
namedStopClass :: Bool -> NamedFoldStop -> OutcomeClass
namedStopClass staged = \case
    NamedProviderDown _ -> NodeUnavailable
    NamedTransaction (NodeDown _) attempt -> stopClass (not staged && settled attempt) True
    _ -> ClientRefusal
  where
    settled = \case
        Just (Attempt _ (SettledOnChain _)) -> True
        _ -> False

-- | What a settled fold says as a receipt's fields: the transaction, what it paid, what it folded (the outputs of the fold are named, the checkpoint among them), what it skipped and what it left.
namedDoneFields :: NamedFoldDone -> [(Text, Value)]
namedDoneFields done =
    [ ("registry-state", toJSON ("rebuilt from the public history of its state token" :: String))
    , ("fold-transaction", toJSON (T.unpack (renderTransactionId (transactionId tx))))
    , ("fold-fee", toJSON (show (feeOf tx)))
    , ("left", toJSON (show (doneLeft done)))
    , ("folded", toJSON [object ["output" .= renderTxIn (foldedRef folded), "kind" .= foldedKind folded, "key" .= hex (foldedKeyBytes folded)] | folded <- doneFolded done])
    , ("skipped", toJSON [object ["output" .= renderTxIn ref, "reason" .= reason] | (ref, reason) <- doneSkipped done])
    ]
        <> [("fold-outputs", toJSON [renderTxIn (TxIn (transactionId tx) (TxIx index)) | (index, _) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))])]
  where
    tx = doneTransaction done

{- | What a fold that stopped tells the person running it: why, how far the transaction it signed
got, and that nothing is retried.
-}
renderNamedStop :: NamedFoldStop -> [String]
renderNamedStop =
    map inProviderWords . \case
        NamedFilesRefused refusal ->
            ["ckeri: registry fold " <> phrase Command <> ", before anything was read of the registry: " <> renderRefusal refusal, zeroSpend]
        NamedReadFailed message ->
            ["ckeri: registry fold stopped, the node could not be read: " <> quotationKept message, zeroSpend]
        NamedProviderDown message ->
            ["ckeri: registry fold stopped, the node could not be read: " <> quotationKept message, zeroSpend]
        NamedNotAcquired message ->
            ["ckeri: registry fold stopped, the chain could not be read as one session: " <> quotationKept message, zeroSpend]
        NamedFoldRefused reason observed ->
            ["ckeri: registry fold refused before anything was submitted: " <> reason]
                <> [ "skipped: " <> renderTxIn ref <> " " <> why
                   | (ref, why) <- maybe [] fst observed
                   ]
                <> ["left: " <> show left | Just (_, left) <- [observed]]
                <> [zeroSpend]
        NamedTransaction failure attempt ->
            renderSubmitFailure "registry fold" "fold" False failure
                <> concat [attemptRows "fold" a | Just a <- [attempt]]
                <> ["not retried: no transaction is sent again by this command"]
                <> [zeroSpend | null attempt]
