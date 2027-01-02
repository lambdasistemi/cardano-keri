{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Deploy
Description : Create a fresh registry on a network, step by step

A deployment is a fixed sequence of transactions paid by one wallet: publish the
five scripts a booking reads by reference (the booking
attestation policy, which comes before the application it is a parameter of, the
application, the state script, the hash-proof policy and the checkpoint
validator), then create the registry from a seed. No stake credential is
registered. The seed is a wallet output
chosen before the registry's scripts are derived, because they are derived from
it; no publication spends it, and the genesis spends it as its one input.

Nothing here talks to a node directly: a 'RegistryRuntime' says how to read the
wallet and the outputs the node holds, and how to evaluate, sign, submit and
observe a transaction. The deployment reads chain state only through it.

Every transaction that settles is reported at once. A deployment that stops
names what landed and what did not; it never resubmits a transaction, and a
transaction it cannot see settle is reported as uncertain.

A deployment whose transactions are sent one by one uses the scripts its wallet already carries at its own address,
found by the hash of the script an output carries, and publishes only the others: a deployment that stopped and is
run again does not publish what it finds there. A deployment that stages its transactions publishes every script.
-}
module Cardano.KERI.Deployment.Registry.Deploy (
    -- * What a deployment is given
    DeployRequest (..),

    -- * What it does and what it reports
    Step (..),
    stepName,
    allSteps,
    stepsFor,
    deployNeedMs,
    withChunkCertificate,
    Landed (..),
    DeployError (..),
    DeployFailure (..),
    Deployed (..),
    deployRegistry,
    deployRegistryTelling,
    DeployPlan (..),

    -- * The terms a registry is deployed with
    TermRefusal (..),
    refuseTerms,
    refuseTermsUnder,

    -- * What a deployment derives
    releaseIdentityOf,
    seedMinimumLovelace,
    chooseSeed,
) where

import Cardano.Crypto.Hash (hashToBytes)
import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
 )
import Cardano.KERI.AID.Checkpoint.FreezeBond (freezeBondValid)
import Cardano.KERI.AID.Checkpoint.Registration (validRegistrationDeposit)
import Cardano.KERI.AID.Checkpoint.Value (checkpointMinAda)
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..), claimTermsAdmitted)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
    stateTokenName,
 )
import Cardano.KERI.Deployment.Registry.Chain (
    RegistryRuntime (..),
    UnderDeclared,
    ValidityEnd (..),
    declareUnits,
    describePurposesDiffer,
    renderBudgetOver,
    underDeclaredIn,
 )
import Cardano.KERI.Deployment.Registry.Files (
    ReferenceRecord (..),
    ScriptReference (..),
 )
import Cardano.KERI.Deployment.Registry.Rebuild (rebuildingExpired)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (isFundable, isPlainFunding)
import Cardano.KERI.Deployment.Registry.Transaction.Checkpoint (premiumOutputMinimum)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (createConfiguration, publishReferenceScript, publishReferenceScriptAndSeed, publishSeed)
import Cardano.KERI.Deployment.Registry.Transaction.Types (FundingRules, Payer (..), RegistryDeployment (..), RegistryTransactionError (..), applicationPolicyId, configurationTokenName, outputReferenceOf, scriptOfProgram)
import Cardano.KERI.Deployment.Script (Blueprint, CheckpointTerms (..), Observers (..), ScriptArtifact (..), extractCompiledCodeExact, refutationRule)
import Cardano.KERI.Deployment.TransactionRuntime (
    TransactionRuntime (..),
    transactionId,
 )
import Cardano.Ledger.Address (Addr)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.PParams (ppMaxTxExUnitsL)
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Scripts.Data (Datum (NoDatum))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (
    collateralInputsTxBodyL,
    feeTxBodyL,
    outputsTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    coinTxOutL,
    datumTxOutL,
    getMinCoinTxOut,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.BaseTypes (
    Inject (..),
    Network (..),
    StrictMaybe (SJust, SNothing),
    TxIx (..),
 )
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams, Script, hashScript)
import Cardano.Ledger.Hashes (SafeToHash (originalBytes), ScriptHash, extractHash)
import Cardano.Ledger.Mary.Value (
    AssetName (..),
    MaryValue (..),
    MultiAsset (..),
 )
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId, TxIn (..), unTxId)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult, SlotNo (..))
import Control.Exception (Exception (..), SomeException, throwIO, try)
import Control.Monad (forM, forM_, unless, when)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.IORef (IORef, modifyIORef', newIORef, readIORef, writeIORef)
import Data.List (find, sort, sortOn)
import Data.List.NonEmpty (NonEmpty (..), nonEmpty)
import Data.List.NonEmpty qualified as NonEmpty
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe, isJust, isNothing, listToMaybe)
import Data.Ord (Down (..))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Lens.Micro ((&), (.~), (^.))
import Singular.Registry.TxBuilder.Internal (scriptHashBytes)

-- | The journal step a transaction of the deployment is named for: what the command prints and Singular's journal records.
stepName :: Step -> Text
stepName = \case
    PublishAttestation -> "publish-booking-attestation"
    PublishApplication -> "publish-application"
    PublishState -> "publish-state-script"
    PublishHashProof -> "publish-hash-proof"
    PublishChunkCertificate -> "publish-chunk-certificate"
    PublishFactPolicy -> "publish-fact-policy"
    PublishChangePolicy -> "publish-change-policy"
    PublishClaimPolicy -> "publish-claim-policy"
    PublishCheckpoint -> "publish-checkpoint-validator"
    CreateRegistry -> "create-registry"
    CreateSeed -> "create-seed-output"

-- | What a deployment is asked to create.
data DeployRequest = DeployRequest
    { requestTerms :: !RegistryTerms
    , requestBlueprint :: !Blueprint
    , requestPayer :: !Addr
    -- ^ the wallet's address: change returns to it
    , requestReferenceLovelace :: !(Maybe Integer)
    -- ^ what each published output holds; the ledger's minimum for it when absent
    }

-- | What a run is going to do, once it has looked at the wallet.
data DeployPlan = DeployPlan
    { planUsed :: ![(Step, TxIn)]
    -- ^ the publications already on the chain and used as they are, in the order of the steps
    , planSends :: !Int
    -- ^ how many transactions are left to send
    }
    deriving stock (Eq, Show)

-- | What a run keeps as it goes: what landed, and what it uses without publishing it.
data Notes = Notes
    { notedLanded :: !(IORef [Landed])
    , notedUsed :: !(IORef [(Step, TxIn)])
    }

-- | The transactions of a deployment, in the order they are submitted.
data Step
    = PublishAttestation
    | PublishApplication
    | PublishState
    | PublishHashProof
    | -- | the chunk-certificate policy the hash-proof policy is applied to, of a blueprint that has it
      PublishChunkCertificate
    | -- | the fact policy of the attested generation
      PublishFactPolicy
    | -- | the change policy of the attested generation
      PublishChangePolicy
    | -- | the policy that attests a suspension claim
      PublishClaimPolicy
    | PublishCheckpoint
    | CreateRegistry
    | {- | the output the registry is created from, made alone: every script that names no seed is already on the
      chain, so no publication is left to make it
      -}
      CreateSeed
    deriving stock (Eq, Show, Enum, Bounded)

{- | Every step of a deployment, in order: the two policies whose change attestation the
checkpoint requires are published before the checkpoint's own reference script. No step registers a
stake credential, withdraws or certifies anything.
-}
allSteps :: [Step]
allSteps =
    [ PublishAttestation
    , PublishApplication
    , PublishState
    , PublishHashProof
    , PublishFactPolicy
    , PublishChangePolicy
    , PublishClaimPolicy
    , PublishCheckpoint
    , CreateRegistry
    ]

-- | The steps with the publication of the chunk-certificate policy after the hash-proof policy's.
withChunkCertificate :: [Step] -> [Step]
withChunkCertificate = concatMap (\step -> if step == PublishHashProof then [step, PublishChunkCertificate] else [step])

{- | The steps the deployment of a blueprint takes, in order: the steps of a deployment, with the publication of the chunk-certificate
policy after the hash-proof policy when the blueprint has the policy.
-}
stepsFor :: Blueprint -> [Step]
stepsFor blueprint
    | hasCertificate = withChunkCertificate base
    | otherwise = base
  where
    base = allSteps
    hasCertificate = isJust (extractCompiledCodeExact "chunk_certificate.chunk_certificate.mint" blueprint)

{- | What a deploy gives one transaction, in milliseconds. Measured with release 0.14.0 on a chain of five hundred slots
of 0.1 s: from the moment a run of ten transactions signed from a vault reads the tip to the last of them on the chain,
15 to 19 s, and 24 s on a loaded machine. Ten of these are 25 s.

A deploy runs out of time when its bodies end with two different epochs: each step reads its end as it is built, and a step built in
the last ten seconds of an epoch waits for the next epoch's window, so the bodies before it are too old by the time they are sent.
-}
transactionAllowanceMs :: Integer
transactionAllowanceMs = 2_500

{- | How long, in milliseconds, a deploy of this many steps needs a body built now to live. A staged run builds every body first and sends them one after another, so the first has
to live until the last is sent; a run that sends each body as it is built needs one transaction's time.
-}
deployNeedMs :: Bool -> Int -> Integer
deployNeedMs staged steps = transactionAllowanceMs * if staged then toInteger steps else 1

-- | A transaction that settled, with what it cost and what it leaves locked.
data Landed = Landed
    { landedStep :: !Step
    , landedTransaction :: !TxId
    , landedFee :: !Integer
    -- ^ the fee the transaction paid, in lovelace
    , landedLocked :: !Integer
    -- ^ the lovelace it leaves held in outputs and deposits: every output but the change, and the deposits it pays
    , landedCollateral :: !Integer
    -- ^ the lovelace of the outputs the transaction names as collateral: posted, and taken only if a script fails
    , landedValidUntil :: !(Maybe Integer)
    -- ^ the exclusive upper slot of the validity of the transaction that landed, as its signed body carries it
    }
    deriving stock (Eq, Show)

-- | Why a deployment stopped.
data DeployError
    = -- | the terms are refused before any transaction
      TermsRefused ![TermRefusal]
    | -- | the terms name another network than the node's
      NetworkDisagrees !Integer
    | -- | the registry's scripts cannot be derived from the terms
      ScriptsRefused !String
    | -- | the wallet holds no output to create the registry from
      NoSeedOutput
    | -- | the seed the scripts are derived from is spent before the genesis
      SeedSpent !OutputReference
    | {- | the outputs the publications may spend hold less than they cost: what they cost at the least, what is held, and the seed
      kept from an earlier run, which is not counted
      -}
      FundsBelowRequirement !Integer !Integer !(Maybe TxIn)
    | {- | only the creation is left to send and what the wallet holds besides its seed cannot pay for it: what is held,
      and the seed
      -}
      CreationUnfunded !Integer !TxIn
    | -- | a published output vanished before the genesis read it
      ReferenceVanished !TxIn
    | -- | a builder refused
      BuildRefused !RegistryTransactionError
    | -- | the node's evaluation of a transaction named a failing purpose
      EvaluationFailed !String
    | -- | the node's evaluation did not answer for exactly the purposes the builder declared
      PurposesDiffer !String
    | -- | the budgets measured exceed what a transaction may declare
      BudgetExceeded !String
    | {- | the transaction at the units it declares was evaluated before it was signed for submission, and a purpose needs more than it
      declares for it
      -}
      UnitsUnderDeclared !(NonEmpty (UnderDeclared String))
    | -- | the node or the key refused the signature
      SigningRefused !String
    | -- | the node could not be read
      NodeFailed !String
    | -- | the provider could not be reached, or failed at its backend
      NodeDown !String
    | -- | the interval from the tip is too short for a finite validity end: the step was not built or handed over
      NoWindow
    | -- | a body built now can be put on the chain for less than this run needs, both in milliseconds: nothing was built
      WindowEndsTooSoon !Integer !Integer
    deriving stock (Eq, Show)

-- | A deployment that did not complete: what landed, where it stopped and what did not land.
data DeployFailure = DeployFailure
    { failureLanded :: ![Landed]
    , failureStoppedAt :: !(Maybe Step)
    -- ^ the step that failed; absent when nothing was attempted
    , failureNotLanded :: ![Step]
    -- ^ every step that did not land
    , failureCause :: !DeployError
    }
    deriving stock (Eq, Show)

-- | A deployment that completed.
data Deployed = Deployed
    { deployedIdentity :: !ReleaseIdentity
    , deployedRecord :: !ReferenceRecord
    , deployedLanded :: ![Landed]
    }
    deriving stock (Eq, Show)

-- | A term, or a pair of terms, the registry cannot be deployed with.
data TermRefusal
    = -- | a term that is an amount or a duration is below zero
      NegativeTerm !Text
    | -- | the checkpoint deposit is below its floor
      DepositBelowFloor
    | -- | the freeze bond is below its floor
      FreezeBondBelowFloor
    | -- | the network discriminator is not 0 (a test network) or 1 (the main one)
      NetworkDiscriminatorNotZeroOrOne
    | -- | the application's minimum ADA is not the checkpoint validator's
      MinimumAdaNotTheCheckpoints
    | -- | the termination carrier and the tip exceed the minimum ADA
      TerminationCarrierExceedsMinimumAda
    | -- | the claim window is not positive, or the treasury amount of a refuted claim is not between one lovelace and the stake
      ClaimTermsNotAdmitted
    | -- | the premium cannot fund the output that pays it: the premium supplied, then the ledger's minimum for that output
      PremiumBelowOutputMinimum !Integer !Integer
    deriving stock (Eq, Show)

{- | What is wrong with the terms under the protocol parameters, before a transaction: a premium below the ledger's
minimum for the output that pays it, zero included, cannot fund that output on its own.
-}
refuseTermsUnder :: PParams ConwayEra -> RegistryTerms -> [TermRefusal]
refuseTermsUnder parameters terms =
    [ PremiumBelowOutputMinimum premium required
    | let premium = termsPremium (registryCheckpointTerms terms)
          required = premiumOutputMinimum parameters
    , premium >= 0
    , premium < required
    ]

{- | Everything wrong with the terms, before a transaction: each amount or
duration at or above zero, the deposit and the freeze bond at their floors,
the network discriminator one a release identity can name, and the amounts the
application and the checkpoint validator both carry in agreement. The retract
time of the application is not a term: it is zero.
-}
refuseTerms :: RegistryTerms -> [TermRefusal]
refuseTerms terms =
    [NegativeTerm name | (name, value) <- amounts, value < 0]
        <> [DepositBelowFloor | not (validRegistrationDeposit (termsDeposit checkpoint))]
        <> [FreezeBondBelowFloor | not (freezeBondValid (termsFreezeBond checkpoint))]
        <> [NetworkDiscriminatorNotZeroOrOne | termsNetwork checkpoint `notElem` [0, 1]]
        <> [MinimumAdaNotTheCheckpoints | registryMinimumAda terms /= checkpointMinAda]
        <> [ClaimTermsNotAdmitted | not (claimTermsAdmitted (termsClaim checkpoint))]
        <> [ TerminationCarrierExceedsMinimumAda
           | registryTerminationCarrier terms >= 0
           , registryTerminationCarrier terms + minimumTip' > registryMinimumAda terms
           ]
  where
    checkpoint = registryCheckpointTerms terms
    parameters = registryParameters terms
    minimumTip' = minimumTip parameters
    amounts =
        [ ("registration-cost", registrationCost parameters)
        , ("minimum-tip", minimumTip')
        , ("process-time", processTime parameters)
        , ("booking-width", bookingWidth parameters)
        , ("deposit", termsDeposit checkpoint)
        , ("freeze-bond", termsFreezeBond checkpoint)
        , ("premium", termsPremium checkpoint)
        , ("minimum-ada", registryMinimumAda terms)
        , ("termination-carrier", registryTerminationCarrier terms)
        ]

{- | The release identity of a deployed registry: the network, the release of
the application, the seed, the checkpoint validator and the amounts.
-}
releaseIdentityOf :: RegistryTerms -> RegistryScripts -> ReleaseIdentity
releaseIdentityOf terms scripts =
    ReleaseIdentity
        { riNetwork = termsNetwork checkpoint
        , riRelease =
            Release
                { rlApplicationPolicy = application
                , rlApplicationCredential = application
                , rlStateProgram = scriptsStateHash scripts
                , rlStatePolicy = scriptsStateHash scripts
                }
        , riSeed = scriptsSeed scripts
        , riCheckpointValidator =
            scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts))
        , riDeposit = termsDeposit checkpoint
        , riFreezeBond = termsFreezeBond checkpoint
        , riPremium = termsPremium checkpoint
        , riMinimumAda = registryMinimumAda terms
        , riTerminationCarrier = registryTerminationCarrier terms
        , riMaxEquivocators = registryMaxEquivocators terms
        , riApplicationParameters = registryParameters terms
        , riClaimTerms = Just (termsClaim checkpoint)
        }
  where
    checkpoint = registryCheckpointTerms terms
    application = scriptHashBytes (artifactScriptHash (scriptsApplication scripts))

{- | What an output must hold to be a seed: the genesis pays two records and a
fee out of it and the outputs that fund it.
-}
seedMinimumLovelace :: Integer
seedMinimumLovelace = 10_000_000

{- | The output the registry is created from when no run that stopped left the wallet scripts of another: of the
wallet's outputs that hold nothing but lovelace and at least 'seedMinimumLovelace', the one with the least, so the
larger ones remain to pay for the publications.
-}
chooseSeed :: FundingRules -> [(TxIn, TxOut ConwayEra)] -> Maybe (TxIn, TxOut ConwayEra)
chooseSeed rules = listToMaybe . seedCandidates rules

-- | The outputs that can be a seed, the one with the least lovelace first.
seedCandidates :: FundingRules -> [(TxIn, TxOut ConwayEra)] -> [(TxIn, TxOut ConwayEra)]
seedCandidates rules wallet =
    sortOn
        (\(ref, out) -> (coinOf out, ref))
        [ output
        | output@(_, out) <- wallet
        , isPlainFunding rules out
        , coinOf out >= seedMinimumLovelace
        ]

-- ---------------------------------------------------------------------
-- The deployment
-- ---------------------------------------------------------------------

newtype Stop = Stop (Maybe Step, DeployError)
    deriving stock (Show)

instance Exception Stop

{- | Create a registry: choose the seed, derive the scripts, publish them and
create the registry. It registers no reward account: a conviction needs those
of its two observers registered, and no command does that. No transaction is built
before the terms are accepted and the scripts derived, and the genesis is not
built before the seed is read unspent. The wallet is read again before each
transaction, and the seed is never among the outputs a publication may spend.
-}
deployRegistry :: RegistryRuntime -> (Landed -> IO ()) -> DeployRequest -> IO (Either DeployFailure Deployed)
deployRegistry = deployRegistryTelling (\_ -> pure ()) (\_ _ -> pure ())

{- | 'deployRegistry', telling what it has found on the chain and how much is left to send before it sends anything, and,
once it is known, the seed with the steps whose scripts are derived from it.
-}
deployRegistryTelling :: (DeployPlan -> IO ()) -> (TxIn -> [Step] -> IO ()) -> RegistryRuntime -> (Landed -> IO ()) -> DeployRequest -> IO (Either DeployFailure Deployed)
deployRegistryTelling onPlan onSeed runtime onLanded request = do
    notes <- Notes <$> newIORef [] <*> newIORef []
    outcome <- try (run notes)
    landed <- reverse <$> readIORef (notedLanded notes)
    used <- readIORef (notedUsed notes)
    pure $ case outcome of
        Right deployed -> Right deployed{deployedLanded = landed}
        Left (Stop (step, cause)) ->
            Left
                DeployFailure
                    { failureLanded = landed
                    , failureStoppedAt = step
                    , failureNotLanded =
                        [s | s <- stepsFor (requestBlueprint request), s `notElem` map landedStep landed, s `notElem` map fst used]
                    , failureCause = cause
                    }
  where
    terms = requestTerms request
    transactions = rtTransactions runtime
    network = rtNetwork runtime
    payerAddress' = requestPayer request

    -- the upper slot of the transaction a step builds, read once at the start of the step: the discovery and the final
    -- builds of a step share it, and a step that has none usable is not built
    endOf step =
        onNode (Just step) (rtValidityEnd runtime) >>= \case
            EndNotSet -> pure Nothing
            EndAt slot -> pure (Just slot)
            NoUsableWindow -> stop (Just step) NoWindow

    stop :: Maybe Step -> DeployError -> IO a
    stop step cause = throwIO (Stop (step, cause))

    onNode :: Maybe Step -> IO a -> IO a
    onNode step action =
        try @SomeException action >>= either (stop step . (\failure -> maybe (NodeFailed (displayException failure)) NodeDown (rtProviderOutage runtime failure))) pure

    -- the wallet as the node holds it now, without the seed
    spendable runtime' step withheld = do
        wallet <- onNode step (rtUtxosAt runtime' payerAddress')
        pure [output | output@(ref, out) <- wallet, ref `notElem` withheld, isFundable out]

    -- what the run means to use is read again before it sends anything more: an output spent since the look ends the run
    stillThere notes step = do
        used <- readIORef (notedUsed notes)
        unless (null used) $ do
            found <- onNode (Just step) (rtOutputs runtime (Set.fromList (map snd used)))
            forM_ used $ \(_, ref) ->
                unless (Map.member ref found) $ stop (Just step) (ReferenceVanished ref)

    -- leave one transaction through the write path of the command, then report it
    settle runtime' notes step known tx = do
        stillThere notes step
        -- a failure the write path names is its own and ends the run as it names it
        signed <- rtSettle runtime' (stepName step) tx
        let landed = Landed step (transactionId signed) (feeOf signed) (lockedBy signed) (collateralOf known signed) (validUntilOf signed)
        modifyIORef' (notedLanded notes) (landed :)
        onLanded landed
        pure signed

    -- a transaction without scripts: built once, from the wallet as it stands
    -- (a body whose validity window closed is built again from the tip, with a window of its own)
    publication notes withheld step build = rebuildingExpired runtime (stepName step) $ \runtime' -> do
        end <- endOf step
        params <- onNode (Just step) (trQueryProtocolParams transactions)
        wallet <- spendable runtime' (Just step) withheld
        tx <-
            either
                (stop (Just step) . BuildRefused)
                pure
                (build params (Payer payerAddress' wallet (rtFunding runtime)) end)
        signed <- settle runtime' notes step Map.empty tx
        pure (TxIn (transactionId signed) (TxIx 0))

    publishScript notes withheld lovelace step script =
        publication notes withheld step $ \params payer end ->
            publishReferenceScript
                end
                params
                payer
                ( Coin
                    ( fromMaybe
                        (minimumHolding params (scriptHolder payerAddress' script))
                        lovelace
                    )
                )
                script

    -- a transaction with script purposes: measured, then built under the measured budgets
    budgeted notes withheld step refused build = rebuildingExpired runtime (stepName step) $ \runtime' -> do
        end <- endOf step
        params <- onNode (Just step) (trQueryProtocolParams transactions)
        wallet <- spendable runtime' (Just step) withheld
        let built budgets =
                either (stop (Just step) . refused wallet) pure (build params wallet budgets end)
        (discovery, expected) <- built Map.empty
        signedDiscovery <-
            onNode (Just step) (trSign transactions discovery)
                >>= either (stop (Just step) . SigningRefused . show) pure
        evaluated <- onNode (Just step) (trEvaluate transactions signedDiscovery)
        measured <- measure False signedDiscovery step expected evaluated
        budgets <-
            either
                (stop (Just step) . BudgetExceeded . renderBudgetOver)
                pure
                (declareUnits (params ^. ppMaxTxExUnitsL) measured)
        (final, finalExpected) <- built budgets
        when (finalExpected /= expected) $
            stop (Just step) (PurposesDiffer "the purposes changed under the measured budgets")
        -- the transaction as it will be submitted is evaluated at the units it declares before it is signed for submission
        signedFinal <-
            onNode (Just step) (trSign transactions final)
                >>= either (stop (Just step) . SigningRefused . show) pure
        needed <- onNode (Just step) (trEvaluate transactions signedFinal) >>= measure True signedFinal step finalExpected
        forM_ (nonEmpty (underDeclaredIn final needed)) (stop (Just step) . UnitsUnderDeclared)
        settle runtime' notes step (Map.fromList wallet) final

    run notes = do
        let refusals = refuseTerms terms
        unless (null refusals) $ stop Nothing (TermsRefused refusals)
        let discriminator = termsNetwork (registryCheckpointTerms terms)
        when (discriminator /= networkDiscriminator network) $
            stop Nothing (NetworkDisagrees discriminator)
        -- which rotation refutes a claim is the blueprint's to say: one that does not say is refused before anything is read or sent
        rule <- either (stop Nothing . ScriptsRefused) pure (refutationRule (requestBlueprint request))
        -- what the ledger asks of the output that pays the premium is the protocol parameters' to say
        premiumParameters <- onNode Nothing (trQueryProtocolParams transactions)
        let underParameters = refuseTermsUnder premiumParameters terms
        unless (null underParameters) $ stop Nothing (TermsRefused underParameters)
        wallet0 <- onNode Nothing (rtUtxosAt runtime payerAddress')
        smallest <- maybe (stop Nothing NoSeedOutput) (pure . fst) (chooseSeed (rtFunding runtime) wallet0)
        let derivedFor seed =
                either
                    (stop Nothing . ScriptsRefused)
                    (\attested -> pure (attestedScripts attested, Just (attestedPolicies attested)))
                    (deriveAttestedRegistryScripts terms (outputReferenceOf seed) (requestBlueprint request))
            -- what changes with the seed: unknown in a chained deployment until the seed is made
            seedBound = PublishCheckpoint : [PublishChangePolicy | isJust (registryMaxEquivocators terms)]
            carriedOf (scripts, policies)
                | rtStaged runtime = 0
                | otherwise =
                    length
                        [ step
                        | (step, script) <- publicationsOf scripts policies
                        , step `elem` seedBound
                        , isJust (publishedAt script wallet0)
                        ]
        ofSmallest <- derivedFor smallest
        -- an earlier run that stopped left the scripts of its seed in the wallet, and its change may since hold less
        -- than that seed does: a run takes the output whose own scripts the wallet carries the most of. A script
        -- derived from a seed holds the name the registry of that seed takes, so scripts are derived only for the
        -- outputs whose name a carried script holds: of the others the wallet carries none
        let carriedBytes = [originalBytes script | (_, out) <- wallet0, SJust script <- [out ^. referenceScriptTxOutL]]
            application = scriptHashBytes (artifactScriptHash (scriptsApplication (fst ofSmallest)))
            named ref = case stateTokenName (outputReferenceOf ref) application of
                Right name -> any (name `BS.isInfixOf`) carriedBytes
                Left _ -> False
        others <-
            if rtStaged runtime
                then pure []
                else forM [ref | (ref, _) <- seedCandidates (rtFunding runtime) wallet0, ref /= smallest, named ref] $ \ref ->
                    (ref,) <$> derivedFor ref
        -- of equals the first, and the first is the one with the least lovelace
        let ranked = (smallest, ofSmallest) :| others
            (carried, (candidate, (scripts0, policies0))) =
                NonEmpty.head (NonEmpty.sortWith (Down . fst) (fmap (\at@(_, derived) -> (carriedOf derived, at)) ranked))
            -- a wallet whose only output of lovelace alone is the seed candidate has nothing to pay the publications
            -- with once the seed is set aside: the first publication then makes the seed, as public
            -- Singular's chained seed does, and the registry is created from it. Not when the wallet already carries
            -- scripts of that candidate: a new seed would pay for them again
            chained = carried == 0 && null [ref | (ref, out) <- wallet0, ref /= candidate, isFundable out]
        let lovelace = requestReferenceLovelace request
            publications0 = publicationsOf scripts0 policies0
            -- what the wallet already carries at its own address is used, not published again, by a run that sends each
            -- transaction as it is built; a run that stages them publishes everything
            used
                | rtStaged runtime = []
                | otherwise =
                    [ (step, ref)
                    | (step, script) <- publications0
                    , not (chained && step `elem` seedBound)
                    , Just ref <- [publishedAt script wallet0]
                    ]
            toPublish = [entry | entry@(step, _) <- publications0, step `notElem` map fst used]
            -- in a chained deployment the seed is made by the first publication sent that names no seed, or alone
            seedMaker = find ((`notElem` seedBound) . fst) toPublish
        writeIORef (notedUsed notes) used
        onPlan (DeployPlan used (length toPublish + (if chained && isNothing seedMaker then 2 else 1)))
        -- the publications are paid from outputs that carry nothing but lovelace and assets: if those hold
        -- less than the outputs still to be published must hold, nothing is submitted
        checkParams <- onNode Nothing (trQueryProtocolParams transactions)
        let needed = sum [fromMaybe (minimumHolding checkParams (scriptHolder payerAddress' script)) lovelace | (_, script) <- toPublish]
            held
                | chained = sum [coinOf out | (_, out) <- wallet0, isFundable out] - seedMinimumLovelace
                | otherwise = sum [coinOf out | (ref, out) <- wallet0, ref /= candidate, isFundable out]
        when (held < needed) $
            stop Nothing (FundsBelowRequirement needed held (if carried > 0 then Just candidate else Nothing))
        -- nothing is built yet: a body built now has to live until this run has sent what it builds
        life <- onNode (listToMaybe (stepsFor (requestBlueprint request))) (rtBodyLife runtime)
        let need = deployNeedMs (rtStaged runtime) (length (stepsFor (requestBlueprint request)))
        forM_ life $ \left -> when (left < need) $ stop Nothing (WindowEndsTooSoon left need)
        (made, seedIn) <-
            if chained
                then case seedMaker of
                    Just (step, script) -> do
                        published <-
                            publication notes [] step $ \params payer end ->
                                publishReferenceScriptAndSeed
                                    end
                                    params
                                    payer
                                    (Coin (fromMaybe (minimumHolding params (scriptHolder payerAddress' script)) lovelace))
                                    (Coin seedMinimumLovelace)
                                    script
                        pure ([(step, published)], case published of TxIn created _ -> TxIn created (TxIx 1))
                    Nothing -> do
                        seed <-
                            publication notes [] CreateSeed $ \params payer end ->
                                publishSeed end params payer (Coin seedMinimumLovelace)
                        pure ([], seed)
                else pure ([], candidate)
        onSeed seedIn seedBound
        -- The protected change policy is applied to the registry identity,
        -- which becomes known when the first publication creates its seed.
        -- Its provisional hash was used only to size the funding requirement.
        let seedIndependentPolicies = fmap $ \attested ->
                ( artifactScriptHash (attestationFact attested)
                , case registryMaxEquivocators terms of
                    Nothing -> Just (artifactScriptHash (attestationChange attested))
                    Just _ -> Nothing
                )
        (scripts, policies) <- if chained then derivedFor seedIn else pure (scripts0, policies0)
        let already = used <> made
            unchanged step = lookup step (publicationsOf scripts policies) == lookup step publications0
        unless (seedFreeHashes scripts == seedFreeHashes scripts0 && seedIndependentPolicies policies == seedIndependentPolicies policies0 && all (unchanged . fst) already) $
            stop (Just (maybe PublishAttestation fst (listToMaybe made))) (ScriptsRefused "the scripts the first publications carry depend on the seed")
        let deployment = RegistryDeployment network terms scripts policies rule
            observers = scriptsObservers scripts
            publishedScript step script =
                maybe (publishScript notes [seedIn] lovelace step script) pure (lookup step already)
        attestationIn <-
            publishedScript PublishAttestation $
                scriptOfProgram (artifactProgram (scriptsAttestation scripts))
        applicationIn <-
            publishedScript PublishApplication $
                scriptOfProgram (artifactProgram (scriptsApplication scripts))
        stateIn <-
            publishedScript PublishState (scriptOfProgram (scriptsStateProgram scripts))
        hashProofIn <-
            publishedScript PublishHashProof $
                scriptOfProgram (artifactProgram (observerHashProof observers))
        certificateIn <-
            traverse
                (publishedScript PublishChunkCertificate . scriptOfProgram . artifactProgram)
                (observerChunkCertificate observers)
        policyIns <- case policies of
            Nothing -> pure Nothing
            Just attested -> do
                factIn <- publishedScript PublishFactPolicy (scriptOfProgram (artifactProgram (attestationFact attested)))
                changeIn <- publishedScript PublishChangePolicy (scriptOfProgram (artifactProgram (attestationChange attested)))
                pure (Just (factIn, changeIn))
        claimIn <-
            publishedScript PublishClaimPolicy $
                scriptOfProgram (artifactProgram (scriptsClaim scripts))
        checkpointIn <-
            publishedScript PublishCheckpoint $
                scriptOfProgram (artifactProgram (scriptsCheckpoint scripts))
        -- the genesis: the seed is read unspent, with the outputs the genesis reads by reference
        found <-
            onNode (Just CreateRegistry) $
                rtOutputs
                    runtime
                    (Set.fromList [seedIn, applicationIn, stateIn])
        seedOut <-
            maybe
                (stop (Just CreateRegistry) (SeedSpent (outputReferenceOf seedIn)))
                pure
                (Map.lookup seedIn found)
        references <-
            traverse
                ( \ref ->
                    maybe
                        (stop (Just CreateRegistry) (ReferenceVanished ref))
                        (pure . (,) ref)
                        (Map.lookup ref found)
                )
                [applicationIn, stateIn]
        -- with everything else already on the chain, a creation the wallet cannot pay for is told by what it lacks
        let creationRefused wallet = \case
                NotEnoughFunds _ | onlyTheCreation -> unfunded
                FeeRefused _ | onlyTheCreation -> unfunded
                refusal -> BuildRefused refusal
              where
                onlyTheCreation = null toPublish && not chained
                unfunded = CreationUnfunded (sum (map (coinOf . snd) wallet)) seedIn
        genesisTx <-
            budgeted notes [seedIn] CreateRegistry creationRefused $ \params funds budgets end ->
                createConfiguration
                    end
                    params
                    deployment
                    references
                    (Payer payerAddress' funds (rtFunding runtime))
                    (seedIn, seedOut)
                    (registryParameters terms)
                    budgets
        configuration <-
            maybe
                (stop (Just CreateRegistry) (NodeFailed "the genesis holds no configuration record"))
                pure
                (configurationIndex deployment scripts genesisTx)
        let genesisId = transactionId genesisTx
            published ref artifactHash =
                ScriptReference (outputReferenceOf ref) (scriptHashBytes artifactHash)
            record =
                ReferenceRecord
                    { recordNetwork = discriminator
                    , recordApplication =
                        published applicationIn (artifactScriptHash (scriptsApplication scripts))
                    , recordState =
                        ScriptReference (outputReferenceOf stateIn) (scriptsStateHash scripts)
                    , recordAttestation =
                        published attestationIn (artifactScriptHash (scriptsAttestation scripts))
                    , recordHashProof =
                        published hashProofIn (artifactScriptHash (observerHashProof observers))
                    , recordChunkCertificate =
                        published <$> certificateIn <*> (artifactScriptHash <$> observerChunkCertificate observers)
                    , recordCheckpoint =
                        published checkpointIn (artifactScriptHash (scriptsCheckpoint scripts))
                    , recordFactPolicy =
                        (\(factIn, _) -> published factIn (maybe (error "policies") (artifactScriptHash . attestationFact) policies)) <$> policyIns
                    , recordChangePolicy =
                        (\(_, changeIn) -> published changeIn (maybe (error "policies") (artifactScriptHash . attestationChange) policies)) <$> policyIns
                    , recordClaimPolicy =
                        Just (published claimIn (artifactScriptHash (scriptsClaim scripts)))
                    , recordConfiguration =
                        outputReferenceOf (TxIn genesisId (TxIx (fromInteger configuration)))
                    , recordRegistryState = outputReferenceOf (TxIn genesisId (TxIx 0))
                    , recordGenesis = transactionIdBytes genesisTx
                    }
        pure
            Deployed
                { deployedIdentity = releaseIdentityOf terms scripts
                , deployedRecord = record
                , deployedLanded = []
                }

-- | The index of the configuration record among the genesis' outputs.
configurationIndex :: RegistryDeployment -> RegistryScripts -> ConwayTx -> Maybe Integer
configurationIndex deployment scripts genesis =
    fmap fst . find (holdsConfiguration . snd) $
        zip [0 ..] (toList (genesis ^. bodyTxL . outputsTxBodyL))
  where
    name = AssetName (SBS.toShort (configurationTokenName (scriptsRegistry scripts)))
    holdsConfiguration out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) ->
            (Map.lookup (applicationPolicyId deployment) assets >>= Map.lookup name)
                == Just 1

-- | The budgets the node measured for exactly the purposes that were declared, for the transaction at the units it declares or not.
measure ::
    Bool ->
    ConwayTx ->
    Step ->
    Set (ConwayPlutusPurpose AsIx ConwayEra) ->
    EvaluateTxResult ConwayEra ->
    IO (Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits)
measure atDeclared tx step expected evaluated = do
    unless (Map.keysSet evaluated == expected) $
        throwIO (Stop (Just step, PurposesDiffer (describePurposesDiffer atDeclared tx expected evaluated)))
    Map.traverseWithKey
        ( \purpose outcome -> case outcome of
            Right units -> pure units
            Left failure ->
                throwIO
                    (Stop (Just step, EvaluationFailed (show purpose <> ": " <> show failure)))
        )
        evaluated

networkDiscriminator :: Network -> Integer
networkDiscriminator = \case
    Testnet -> 0
    Mainnet -> 1

-- ---------------------------------------------------------------------
-- What an output holds
-- ---------------------------------------------------------------------

coinOf :: TxOut ConwayEra -> Integer
coinOf out = let Coin c = out ^. coinTxOutL in c

-- | The script each publication carries, in the order they are sent.
publicationsOf :: RegistryScripts -> Maybe AdvanceAttestation -> [(Step, Script ConwayEra)]
publicationsOf scripts policies =
    [ (PublishAttestation, program (scriptsAttestation scripts))
    , (PublishApplication, program (scriptsApplication scripts))
    , (PublishState, scriptOfProgram (scriptsStateProgram scripts))
    , (PublishHashProof, program (observerHashProof observers))
    ]
        <> [(PublishChunkCertificate, program certificate) | Just certificate <- [observerChunkCertificate observers]]
        <> concat
            [ [(PublishFactPolicy, program (attestationFact attested)), (PublishChangePolicy, program (attestationChange attested))]
            | Just attested <- [policies]
            ]
        <> [ (PublishClaimPolicy, program (scriptsClaim scripts))
           , (PublishCheckpoint, program (scriptsCheckpoint scripts))
           ]
  where
    observers = scriptsObservers scripts
    program = scriptOfProgram . artifactProgram

{- | The output of the paying address that publishing this script again would only repeat: it carries the script, and besides
that lovelace alone, with no datum. The lowest reference when there are several. The script is judged by the hash of the one
the output carries, as the chain holds it.
-}
publishedAt :: Script ConwayEra -> [(TxIn, TxOut ConwayEra)] -> Maybe TxIn
publishedAt script wallet =
    listToMaybe (sort [ref | (ref, out) <- wallet, carries out, holdsLovelaceAlone out, out ^. datumTxOutL == NoDatum])
  where
    carries out = case out ^. referenceScriptTxOutL of
        SJust carried -> hashScript carried == hashScript script
        SNothing -> False
    holdsLovelaceAlone out = case out ^. valueTxOutL of
        MaryValue _ (MultiAsset assets) -> Map.null assets

-- | The output that holds a published script, before it is given its lovelace.
scriptHolder :: Addr -> Script ConwayEra -> TxOut ConwayEra
scriptHolder address script =
    mkBasicTxOut address (inject (Coin 0)) & referenceScriptTxOutL .~ SJust script

{- | The least lovelace the ledger lets an output like this one hold: its
minimum, found again for the size the minimum itself makes it.
-}
minimumHolding :: PParams ConwayEra -> TxOut ConwayEra -> Integer
minimumHolding params out = settleAt (settleAt (settleAt 0))
  where
    settleAt coin =
        let Coin least = getMinCoinTxOut params (out & coinTxOutL .~ Coin coin)
         in max coin least

-- | The bytes of a transaction's id.
transactionIdBytes :: ConwayTx -> ByteString
transactionIdBytes = hashToBytes . extractHash . unTxId . transactionId

{- | The lovelace of the outputs a transaction names as collateral, found among
the outputs it was built from.
-}
collateralOf :: Map TxIn (TxOut ConwayEra) -> ConwayTx -> Integer
collateralOf known tx =
    sum
        [ coinOf out
        | ref <- toList (tx ^. bodyTxL . collateralInputsTxBodyL)
        , Just out <- [Map.lookup ref known]
        ]

-- | The exclusive upper slot a transaction is valid until, if its body has one.
validUntilOf :: ConwayTx -> Maybe Integer
validUntilOf tx = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
    SJust (SlotNo slot) -> Just (toInteger slot)
    SNothing -> Nothing

feeOf :: ConwayTx -> Integer
feeOf tx = let Coin fee = tx ^. bodyTxL . feeTxBodyL in fee

{- | What a transaction leaves locked: the lovelace of every output but the last,
which is the change.
-}
lockedBy :: ConwayTx -> Integer
lockedBy tx =
    sum (map coinOf (dropLast (toList (tx ^. bodyTxL . outputsTxBodyL))))
  where
    dropLast items = take (length items - 1) items

{- | What the scripts published before the seed is known are, by their hashes: the registry the seed names
reaches none of them.
-}
seedFreeHashes :: RegistryScripts -> (ScriptHash, ScriptHash, ByteString, ScriptHash)
seedFreeHashes scripts =
    ( artifactScriptHash (scriptsAttestation scripts)
    , artifactScriptHash (scriptsApplication scripts)
    , scriptsStateHash scripts
    , artifactScriptHash (observerHashProof (scriptsObservers scripts))
    )
