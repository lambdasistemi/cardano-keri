{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Types
Description : The registry a transaction is built against, and the conversions every builder shares

The shared types of the registry's transaction builders (the deployment, the outputs read by reference,
the payer, the validity plan, the errors), the names a deployment fixes (policies, addresses, attestation
names) and the conversions between ledger and Plutus addresses and references.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Types (
    RegistryDeployment (..),
    RegistryReferences (..),
    FundingRules (..),
    Payer (..),
    ValidityPlan (..),
    Budgets,
    BuiltTransaction,
    RegistryTransactionError (..),
    applicationHash,
    checkpointHash,
    hashProofArtifact,
    registryOf,
    seedOf,
    parametersOf,
    applicationPolicyId,
    attestationPolicyId,
    attestationName,
    statePolicyId,
    activeTokenName,
    configurationTokenName,
    locatorTokenName,
    singularIdentity,
    stateTokenNameOfInput,
    singularProofStep,
    registrationApprovalName,
    terminationApprovalName,
    scriptOfProgram,
    applicationAddress,
    stateAddress,
    checkpointAddress,
    endOnly,
    outputReferenceOf,
    repaymentDatumOf,
    repaymentNamedBy,
    repaymentOutput,
    ledgerAddressOf,
    plutusAddressOf,
    validityOf,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    Credential (..),
    OutputReference (..),
    PlutusAddress (..),
    RegistrationData (..),
    RegistryIdentity (..),
    outputReferenceData,
 )
import Cardano.KERI.AID.Cage.Types qualified as Cage
import Cardano.KERI.AID.Checkpoint.Wire (bookingAttestationName)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), RegistryTerms (..))
import Cardano.KERI.Deployment.Script (
    Observers (..),
    ScriptArtifact (..),
    scriptHashBytes,
 )
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Inject (..), Network, StrictMaybe (SJust, SNothing), TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (Script)
import Cardano.Ledger.Credential (Credential (..), StakeReference (..))
import Cardano.Ledger.Hashes (ScriptHash (..), extractHash, unsafeMakeSafeHash)
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.Map.Strict (Map)
import Data.Set (Set)
import Data.Word (Word16)
import Lens.Micro ((&), (.~))
import PlutusCore.Data qualified as PlutusCore
import PlutusLedgerApi.V3 qualified as V3
import PlutusTx.Builtins (toBuiltin)
import Singular.Registry.TrieState qualified as Singular
import Singular.Registry.TxBuilder.Internal (mkInlineDatum, scriptFromBytes)
import Singular.Registry.Types qualified as Singular
import Singular.State.Preimage qualified as Singular
import Singular.State.Script qualified as Singular

-- | The registry a transaction is built against: the chain it runs on and what it is derived from.
data RegistryDeployment = RegistryDeployment
    { deploymentNetwork :: !Network
    , deploymentTerms :: !RegistryTerms
    , deploymentScripts :: !RegistryScripts
    , deploymentPolicies :: !(Maybe AdvanceAttestation)
    -- ^ the two policies of the attested generation, whose checkpoint requires their change attestation; absent in the deployed generation
    }

-- | The outputs a registry's transactions read by reference, once its genesis has settled.
data RegistryReferences = RegistryReferences
    { referenceApplication :: !(TxIn, TxOut ConwayEra)
    -- ^ the application script, published
    , referenceState :: !(TxIn, TxOut ConwayEra)
    -- ^ the state script, published
    , referenceConfiguration :: !(TxIn, TxOut ConwayEra)
    -- ^ the registry's configuration record
    , referenceAttestation :: !(TxIn, TxOut ConwayEra)
    -- ^ the booking attestation policy, published
    , referenceHashProof :: !(TxIn, TxOut ConwayEra)
    -- ^ the hash-proof policy, published
    }

{- | How the outputs that seed, fund and collateralise a transaction are chosen. The two functions are Singular's own
('adaOnlyOut' and 'selectFunding' of its publication builder), handed in by the caller that already depends on Singular:
this library takes no edge to Singular's package, which the write composition may not reach.
-}
data FundingRules = FundingRules
    { ruleAdaOnly :: TxOut ConwayEra -> Bool
    -- ^ whether an output holds lovelace alone and no reference script
    , ruleSelect :: Maybe TxIn -> [(TxIn, TxOut ConwayEra)] -> Either String (TxIn, TxOut ConwayEra)
    -- ^ the output a transaction is funded and collateralised from: the one chosen, or the largest of lovelace alone
    }

-- | Who pays a transaction: the address that receives the change, the outputs that fund it and how they are chosen.
data Payer = Payer
    { payerAddress :: !Addr
    , payerFunds :: ![(TxIn, TxOut ConwayEra)]
    , payerRules :: !FundingRules
    }

-- | A validity interval: the slots the transaction declares and the instants they stand for.
data ValidityPlan = ValidityPlan
    { lowerSlot :: !SlotNo
    , upperSlot :: !SlotNo
    , lowerPosixMs :: !Integer
    , upperPosixMs :: !Integer
    }
    deriving stock (Show, Eq)

{- | The execution units a caller measured for the purposes of a transaction.
A purpose without an entry is declared at a placeholder budget, which is what
a caller evaluates the transaction under to measure it.
-}
type Budgets = Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits

-- | An unsigned transaction and the script purposes it carries.
type BuiltTransaction = (ConwayTx, Set (ConwayPlutusPurpose AsIx ConwayEra))

-- | Why a builder built nothing.
data RegistryTransactionError
    = -- | the payer's outputs do not hold the fee input and the collateral the transaction needs
      NotEnoughFunds !String
    | -- | the ledger's balancing refused the transaction
      BalanceRefused !String
    | -- | the fee does not settle, or the payer's outputs do not cover it
      FeeRefused !String
    | -- | the inception's signed bytes do not hash to its own SAID
      InceptionDoesNotBindItsDigest
    | -- | the genesis was given a seed other than the one its registry is derived from
      SeedIsNotTheRegistrys
    | -- | the transaction, with the outputs that fund it, exceeds the largest size a transaction may have: its size and that limit
      TransactionTooLarge !Integer !Integer
    | -- | the reference scripts of the outputs the transaction spends or reads are over the largest total one transaction may name: their size and that limit
      ReferenceScriptsTooLarge !Integer !Integer
    | -- | an output holds less lovelace than the ledger's least for it: its index, what it holds and that least
      OutputUnderMinimum !Int !Integer !Integer
    | -- | the value of an output is larger than the largest an output may hold: its index, its size in bytes and that largest
      OutputValueTooLarge !Int !Integer !Integer
    | -- | a booking of no request
      NothingToBook
    | InceptionCannotBeBooked !String
    | -- | the output given as the hash proof of a request does not hold the one token the request's inception names
      ProofIsNotTheInceptions !TxIn
    | -- | two requests of one transaction name the exact same output as their hash proof: one output is spent once
      ProofOutputReused !TxIn
    | -- | a burn of no attestation
      NothingToBurn
    | -- | the deployment is of the deployed generation: it has no policies to mint the attestation of a checkpoint move
      NotAnAttestedDeployment
    | -- | the move cannot be built from what it was given: the spent output holds no live checkpoint datum, the successor is none, or the evidence does not carry the fact
      CheckpointMoveRefused !String
    | -- | a chunk of 0 bytes or of more than 1,024 bytes has no certificate: its length
      ChunkOutOfBounds !Int
    | -- | the deployment derives no chunk-certificate policy: an event over 1,024 bytes cannot be certified
      NoChunkCertificatePolicy
    | -- | the certificates given are not those the event needs, or an output given does not hold its certificate
      CertificatesDoNotMatchTheEvent !String
    deriving stock (Eq, Show)

applicationHash :: RegistryDeployment -> ScriptHash
applicationHash = artifactScriptHash . scriptsApplication . deploymentScripts

-- | The registry's state script, as Singular takes it: the program the deployment holds, carried with the transaction.
stateScript :: RegistryDeployment -> Singular.StateScript
stateScript deployment = Singular.StateScript (scriptFromBytes "the state script" (scriptsStateProgram (deploymentScripts deployment))) Singular.Attached

checkpointHash :: RegistryDeployment -> ScriptHash
checkpointHash = artifactScriptHash . scriptsCheckpoint . deploymentScripts

hashProofArtifact :: RegistryDeployment -> ScriptArtifact
hashProofArtifact = observerHashProof . scriptsObservers . deploymentScripts

registryOf :: RegistryDeployment -> RegistryIdentity
registryOf = scriptsRegistry . deploymentScripts

seedOf :: RegistryDeployment -> OutputReference
seedOf = scriptsSeed . deploymentScripts

parametersOf :: RegistryDeployment -> ApplicationParameters
parametersOf = registryParameters . deploymentTerms

scriptAddress :: RegistryDeployment -> ScriptHash -> Addr
scriptAddress deployment hash =
    Addr (deploymentNetwork deployment) (ScriptHashObj hash) StakeRefNull

-- | The policy of the registry's application.
applicationPolicyId :: RegistryDeployment -> PolicyID
applicationPolicyId = PolicyID . applicationHash

-- | The policy of the booking attestation the application is applied to.
attestationPolicyId :: RegistryDeployment -> PolicyID
attestationPolicyId = PolicyID . artifactScriptHash . scriptsAttestation . deploymentScripts

-- | The name of the attestation of the request booked at the given zero-based output index of a transaction.
attestationName :: RegistryDeployment -> Integer -> RegistrationData -> ByteString
attestationName deployment position record =
    bookingAttestationName
        (scriptHashBytes (applicationHash deployment))
        position
        (requestInitialDatum record)
        (requestDeposit record)

-- | The policy of the registry's state script.
statePolicyId :: RegistryDeployment -> PolicyID
statePolicyId = Singular.statePolicy . stateScript

-- | Where the configuration record and the requests are held.
applicationAddress :: RegistryDeployment -> Addr
applicationAddress deployment = scriptAddress deployment (applicationHash deployment)

-- | Where the registry's state is held.
stateAddress :: RegistryDeployment -> Addr
stateAddress deployment = Singular.stateAddress (deploymentNetwork deployment) (stateScript deployment)

-- | Where a fold delivers a checkpoint: the checkpoint validator's address.
checkpointAddress :: RegistryDeployment -> Addr
checkpointAddress deployment = scriptAddress deployment (checkpointHash deployment)

{- | The validity of a transaction that has only an end: from the start of the chain, until the exclusive upper slot,
if it has one.
-}
endOnly :: Maybe SlotNo -> ValidityInterval
endOnly = ValidityInterval SNothing . maybe SNothing SJust

{- | The datum that names the input a payment repays: the fourth constructor of the application's datum sum, holding the
standard output reference (Aiken `application/repayment`, Lean `Interpretation.repays`).
-}
repaymentDatumOf :: TxIn -> PlutusCore.Data
repaymentDatumOf spent = PlutusCore.Constr 3 [outputReferenceData (outputReferenceOf spent)]

{- | The input a repayment datum names: the exact inverse of 'repaymentDatumOf'. It takes what that function writes and
nothing else: another constructor or number of fields, a transaction identifier that is not 32 bytes and an index no
transaction output has name no input.
-}
repaymentNamedBy :: PlutusCore.Data -> Maybe TxIn
repaymentNamedBy = \case
    PlutusCore.Constr 3 [PlutusCore.Constr 0 [PlutusCore.B transaction, PlutusCore.I index]]
        | index >= 0
        , index <= toInteger (maxBound :: Word16) ->
            (\hash -> TxIn (TxId (unsafeMakeSafeHash hash)) (TxIx (fromInteger index))) <$> hashFromBytes transaction
    _ -> Nothing

{- | A payment a step owes for the input it spends: lovelace alone and exactly the repayment datum naming the spent input
inline. Two steps never share one output, and several payments to one address are several of these.
-}
repaymentOutput :: Addr -> Integer -> TxIn -> TxOut ConwayEra
repaymentOutput payee lovelace spent =
    mkBasicTxOut payee (inject (Coin lovelace))
        & datumTxOutL .~ mkInlineDatum (repaymentDatumOf spent)

-- | The ledger reference as the registry's wire reference.
outputReferenceOf :: TxIn -> OutputReference
outputReferenceOf (TxIn (TxId safeHash) (TxIx outputIndex)) =
    OutputReference
        (hashToBytes (extractHash safeHash))
        (fromIntegral outputIndex)

{- | The Plutus address of a ledger address with a key or script payment
credential, with no stake part or a stake credential.
-}

{- | The ledger address a request's refund address stands for on a network, when it is one: a
payment credential and an optional stake credential, each a hash of the length a ledger credential has.
-}
ledgerAddressOf :: Network -> PlutusAddress -> Maybe Addr
ledgerAddressOf network (PlutusAddress payment stake) =
    Addr network <$> credentialOf payment <*> stakeOf stake
  where
    credentialOf = \case
        KeyCredential hash -> KeyHashObj . KeyHash <$> hashFromBytes hash
        ScriptCredential hash -> ScriptHashObj . ScriptHash <$> hashFromBytes hash
    stakeOf = \case
        Nothing -> Just StakeRefNull
        Just credential -> StakeRefBase <$> credentialOf credential

plutusAddressOf :: Addr -> PlutusAddress
plutusAddressOf (Addr _ payment stake) =
    PlutusAddress (credentialOf payment) (stakeOf stake)
  where
    credentialOf = \case
        KeyHashObj (KeyHash hash) -> KeyCredential (hashToBytes hash)
        ScriptHashObj (ScriptHash hash) -> ScriptCredential (hashToBytes hash)
    stakeOf = \case
        StakeRefNull -> Nothing
        StakeRefBase credential -> Just (credentialOf credential)
        StakeRefPtr _ -> error "plutusAddressOf: a pointer stake part has no Plutus address"
plutusAddressOf _ = error "plutusAddressOf: a Byron address has no Plutus address"

validityOf :: ValidityPlan -> ValidityInterval
validityOf validity =
    ValidityInterval (SJust (lowerSlot validity)) (SJust (upperSlot validity))

-- | The registry as Singular names it.
singularIdentity :: RegistryIdentity -> Singular.RegistryIdentity
singularIdentity (RegistryIdentity policy name) =
    Singular.RegistryIdentity (Singular.StatePolicyId policy) (AssetName (SBS.toShort name))

{- | The name of the token that stands for a key in the registry (the asset the representative asset of the Lean identity is), as Singular
names it.
-}
activeTokenName :: RegistryIdentity -> ByteString -> ByteString
activeTokenName registry key = nameBytes (Singular.activeTokenName (singularIdentity registry) key)

{- | A step of the registry's own trie port's proof as Singular's fold redeemer carries it: the builders of the end-to-end journeys and the tests that fold hand their proofs to
Singular's redeemer through it.
-}
singularProofStep :: Cage.ProofStep -> Singular.ProofStep
singularProofStep = \case
    Cage.Branch skip neighbors -> Singular.Branch skip neighbors
    Cage.Fork skip (Cage.Neighbor nibble prefix root) -> Singular.Fork skip (Singular.Neighbor nibble prefix root)
    Cage.Leaf skip key value -> Singular.Leaf skip key value

{- | The name of the approval of a registration (preimage constructor 3): the registry, the key, the address the holding sits at, the hash of its initial datum and the
deposit it holds, as Singular names it.
-}
registrationApprovalName :: RegistryIdentity -> ByteString -> PlutusAddress -> PlutusCore.Data -> Integer -> ByteString
registrationApprovalName registry key holding initialDatum deposit =
    nameBytes
        ( Singular.approvalName
            ( Singular.registrationPreimage
                key
                (singularIdentity registry)
                (ledgerAddress holding)
                (Singular.initialDatumHash initialDatum)
                (V3.Lovelace deposit)
            )
        )
  where
    ledgerAddress (PlutusAddress payment stake) = V3.Address (credential payment) (V3.StakingHash . credential <$> stake)
    credential = \case
        KeyCredential hash -> V3.PubKeyCredential (V3.PubKeyHash (toBuiltin hash))
        ScriptCredential hash -> V3.ScriptCredential (V3.ScriptHash (toBuiltin hash))

-- | The script a program of the registry is, as Singular builds it from its bytes.
scriptOfProgram :: SBS.ShortByteString -> Script ConwayEra
scriptOfProgram = scriptFromBytes "a script of the registry"

-- | The name of the approval of a termination (preimage constructor 4): the registry and the key, as Singular names it.
terminationApprovalName :: RegistryIdentity -> ByteString -> ByteString
terminationApprovalName registry key = nameBytes (Singular.approvalName (Singular.terminationPreimage key (singularIdentity registry)))

-- | The name of the state token of the registry created by spending the input and opened with the application, as Singular names it.
stateTokenNameOfInput :: TxIn -> ByteString -> ByteString
stateTokenNameOfInput seed application = nameBytes (Singular.stateTokenName seed application)

-- | The name of the token of the registry's locator, as Singular names it.
locatorTokenName :: RegistryIdentity -> ByteString
locatorTokenName registry = nameBytes (Singular.locatorTokenName (singularIdentity registry))

-- | The name of the token of the registry's configuration record, as Singular names it.
configurationTokenName :: RegistryIdentity -> ByteString
configurationTokenName registry = nameBytes (Singular.configurationTokenName (singularIdentity registry))

nameBytes :: AssetName -> ByteString
nameBytes (AssetName name) = SBS.fromShort name
