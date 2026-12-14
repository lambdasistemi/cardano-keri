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
    -- * Publish
    PublishRequest (..),
    Published (..),
    PublishRefusal (..),
    PublishFailure (..),
    publishPolicy,
    renderPublishRefusal,
    minimumHolding,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (OutputReference (..))
import Cardano.KERI.Deployment.Registry.Chain (
    Attempt,
    RegistryRuntime (..),
    SubmitError,
    ValidityEnd (..),
    failureOfAttempt,
    feeOf,
    nodeFailure,
    transactPlain,
    tryNode,
 )
import Cardano.KERI.Deployment.Registry.Files (AttestationPolicyRecord (..))
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (contextOfDeployment, deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (publishReferenceScript)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment, scriptOfProgram)
import Cardano.KERI.Deployment.Script (Blueprint, ScriptArtifact (..), scriptHashBytes)
import Cardano.KERI.Deployment.TransactionRuntime (transactionId)
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (outputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, coinTxOutL, getMinCoinTxOut, mkBasicTxOut, referenceScriptTxOutL)
import Cardano.Ledger.BaseTypes (Inject (..), Network (..), StrictMaybe (..), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (PParams, Script)
import Cardano.Ledger.Hashes (extractHash)
import Cardano.Ledger.TxIn (TxId, TxIn (..), unTxId)
import Control.Monad.Trans.Except (ExceptT (..), runExceptT, throwE, withExceptT)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (newIORef, readIORef, writeIORef)
import Lens.Micro ((&), (.~), (^.))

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

-- | Why nothing was published, before a transaction was built.
data PublishRefusal
    = -- | the blueprint does not give the policy applied to the registry's constants
      PolicyNotDerived !String
    | -- | the node shows no slot the publication could be valid until
      NoValidityWindow
    | -- | the transaction built has no output that carries the script
      NoReferenceOutput
    deriving stock (Eq, Show)

data PublishFailure
    = PublishRefused !PublishRefusal
    | PublishTransaction !SubmitError
    deriving stock (Eq, Show)

renderPublishRefusal :: PublishRefusal -> String
renderPublishRefusal = \case
    PolicyNotDerived why -> "policy-not-derived: " <> why
    NoValidityWindow -> "no-validity-window: the interval from the tip is too short to build a publication"
    NoReferenceOutput -> "no-reference-output: the publication built carries the policy's script in no output"

{- | Publish the attestation policy applied to a registry's two constants as the reference script of an output of the payer, in one transaction. The record
names the output: it is the one the transaction built that carries the script, found in the transaction and not assumed.
-}
publishPolicy :: RegistryRuntime -> (Attempt -> IO ()) -> PublishRequest -> IO (Either PublishFailure Published)
publishPolicy rt onAttempt request = do
    attemptRef <- newIORef Nothing
    ran <- tryNode (publishing attemptRef)
    case ran of
        Right result -> pure result
        Left failure -> do
            attempt <- readIORef attemptRef
            pure (Left (PublishTransaction (failureOfAttempt rt attempt failure)))
  where
    reading action = withExceptT (PublishTransaction . nodeFailure rt) (ExceptT (tryNode action))
    publishing attemptRef = runExceptT $ do
        artifact <-
            either (throwE . PublishRefused . PolicyNotDerived) pure $
                deriveFreshnessPolicy (publishBlueprint request) (contextOfDeployment (publishDeployment request))
        end <-
            reading (rtValidityEnd rt) >>= \case
                EndNotSet -> pure Nothing
                EndAt slot -> pure (Just slot)
                NoUsableWindow -> throwE (PublishRefused NoValidityWindow)
        let script = scriptOfProgram (artifactProgram artifact)
        signed <-
            withExceptT PublishTransaction . ExceptT $
                transactPlain rt (publishPayer request) (\attempt -> writeIORef attemptRef (Just attempt) >> onAttempt attempt) $ \params payer ->
                    publishReferenceScript end params payer (Coin (minimumHolding params (publishPayer request) script)) script
        let outputs = toList (signed ^. bodyTxL . outputsTxBodyL)
            index = [ix | (ix, out) <- zip [0 ..] outputs, out ^. referenceScriptTxOutL /= SNothing]
        ix <- case index of
            [one] -> pure one
            _ -> throwE (PublishRefused NoReferenceOutput)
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
