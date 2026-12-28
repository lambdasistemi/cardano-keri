{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Overlay
Description : @ckeri registry overlay@ (#749)

The overlay a signer gives the rule checker of a wallet: the cardano-ledger-rdf overlay document, in its Turtle form, that names the deployed scripts of one
registry by the hashes the chain resolves for its state token, the address the signer pays from (the payer, whose change must return to it) and the attestation
the signer chose to burn. Rule files join on the names written here. The
command reads the chain through the provider and writes one file; it takes no signer and submits nothing.

The Turtle form is written because the document's YAML form cannot name a token whose name is raw bytes, which an attestation's name is.
-}
module Cardano.KERI.Deployment.Registry.Command.Overlay (
    RegistryOverlaySettings (..),
    runRegistryOverlay,
    runRegistryOverlayWith,
    OverlayScripts (..),
    overlayScriptsOf,
    publishedScripts,
    renderOverlay,
    renderLocalOverlay,
) where

import Cardano.Crypto.Hash.Class (hashToBytes)
import Cardano.KERI.AID.Application (RegistryIdentity (..))
import Cardano.KERI.AID.Checkpoint.BountyCommitment (CommitmentFamily (..))
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry (RegistryScripts (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    hex,
    loadPrimaryBlueprint,
    productionResolver,
    renderAddress,
    renderFilesError,
    renderRefusal,
    resolveRegistryFor,
 )
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..), checkFileWritable, writeFileNew)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (contextOfDeployment, deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Transaction.Types (RegistryDeployment (..), configurationTokenName)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, textFields)
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..), deriveCommitmentFamily, scriptHashBytes)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.BaseTypes (Network)
import Cardano.Ledger.Credential (Credential (..), StakeReference (StakeRefNull))
import Cardano.Ledger.Keys (KeyHash (..), KeyRole (..))
import Data.ByteString (ByteString)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import Singular.CLI.Live (receipt)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings (..))

-- | Everything @ckeri registry overlay@ is given: no signer, nothing is spent.
data RegistryOverlaySettings = RegistryOverlaySettings
    { roBlueprint :: !FilePath
    , roProvider :: !ProviderSettings
    , roTrace :: !TraceRequest
    , roRegistry :: !Asset
    , roBurnAttestation :: !(Maybe ByteString)
    -- ^ the name of the attestation the signer chose to burn, when one is chosen
    , roPayer :: !(Maybe Addr)
    -- ^ the address the signer pays from and takes the change at, when the signer names it; without it the overlay holds no payer and the rule refuses
    , roOverlayOut :: !FilePath
    }
    deriving stock (Show, Eq)

-- | The packaged command: the registry is resolved from the chain by its state token.
runRegistryOverlay :: RegistryOverlaySettings -> IO ()
runRegistryOverlay = runRegistryOverlayWith productionResolver

{- | The command over the resolver it is given. The output is asked for before anything is read, and is never overwritten; a state token the chain does not
resolve and a registry of an earlier generation are refused in the resolver's words, with nothing written.
-}
runRegistryOverlayWith :: RegistryResolver -> RegistryOverlaySettings -> IO ()
runRegistryOverlayWith resolver settings = finishCommand (roTrace settings) "registry overlay" $ \tracer -> preflight $ do
    let out = roOverlayOut settings
    checkFileWritable out >>= either (refuse . renderFilesError) pure
    primary <- loadPrimaryBlueprint (roBlueprint settings) >>= either refuse pure
    (identity, record) <-
        resolveRegistryFor tracer resolver "registry overlay" (roBlueprint settings) (roProvider settings) primary (roRegistry settings)
            >>= either refuse pure
    deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
    policy <- either (refuse . ("policy-not-derived: " <>)) pure (deriveFreshnessPolicy primary (contextOfDeployment deployment))
    commitment <- either (refuse . ("commitment-not-derived: " <>)) pure (deriveCommitmentFamily primary)
    let scripts = overlayScriptsOf identity record (scriptHashBytes (artifactScriptHash policy)) commitment (deploymentScripts deployment)
        overlay = renderOverlay scripts (roBurnAttestation settings) (roPayer settings)
    writeFileNew out (TE.encodeUtf8 overlay) >>= either (refuse . renderFilesError) pure
    pure (receipt "registry overlay" Success (textFields [("overlay", T.pack out)]))

-- | The scripts an overlay names, by their hashes: the four of a release and its freshness attestation policy, every other script the deployment published, the two observers a conviction runs and the commitment script.
data OverlayScripts = OverlayScripts
    { osApplication :: !ByteString
    , osStateProgram :: !ByteString
    , osCheckpoint :: !ByteString
    , osAttestationPolicy :: !ByteString
    , osPublished :: ![(Text, ByteString)]
    -- ^ the other scripts the registry's record names: policies that may run, which the rule on carried scripts lets through, and not credentials that may receive an output, which the payment rule does not read (the model's `policies` and `addresses`). Each is named by the label the overlay gives it: the booking attestation policy, the hash proof policy, the chunk certificate policy, the fact policy, the change policy and the claim policy, those the record holds
    , osStateTokenName :: !ByteString
    -- ^ the name of the registry's state token, whose policy is the state program: what a request names its registry by
    , osConfigurationName :: !ByteString
    -- ^ the name of the token of the registry's configuration record, under the application policy, as the deploy builder names it
    , osEnforcementObserver :: !ByteString
    -- ^ the observer that checks the enforcement of a conviction: one of the two scripts whose reward accounts a conviction withdraws 0 lovelace from, so that they run
    , osEntitlementObserver :: !ByteString
    -- ^ the observer that checks the convictor's entitlement: the other of the two
    , osCommitment :: !ByteString
    -- ^ the commitment script of the release, which guards the commitments a convictor opens and whose tokens a conviction and a sweep burn (the model's `policies` and `addresses` both name it)
    }
    deriving stock (Show, Eq)

{- | The scripts of a registry: those of its release identity, the attestation policy derived for it, the other scripts its record says the deployment published and the two observers its
checkpoint validator is applied to; and the names of its two tokens.
-}
overlayScriptsOf :: ReleaseIdentity -> ReferenceRecord -> ByteString -> CommitmentFamily -> RegistryScripts -> OverlayScripts
overlayScriptsOf identity record freshness commitment scripts =
    OverlayScripts
        { osApplication = rlApplicationPolicy release
        , osStateProgram = rlStateProgram release
        , osCheckpoint = riCheckpointValidator identity
        , osAttestationPolicy = freshness
        , osPublished = publishedScripts record
        , osStateTokenName = registryName registry
        , osConfigurationName = configurationTokenName registry
        , osEnforcementObserver = hashOf observerEnforcement
        , osEntitlementObserver = hashOf observerEntitlement
        , osCommitment = cfPolicy commitment
        }
  where
    release = riRelease identity
    registry = scriptsRegistry scripts
    hashOf observer = scriptHashBytes (artifactScriptHash (observer (scriptsObservers scripts)))

-- | The scripts a record names beyond the application, the state program and the checkpoint validator, with the label each takes in the overlay.
publishedScripts :: ReferenceRecord -> [(Text, ByteString)]
publishedScripts record =
    [("ckeri.booking-attestation-policy", scriptHash (recordAttestation record)), ("ckeri.hash-proof-policy", scriptHash (recordHashProof record))]
        <> [("ckeri.chunk-certificate-policy", scriptHash reference) | Just reference <- [recordChunkCertificate record]]
        <> [("ckeri.fact-policy", scriptHash reference) | Just reference <- [recordFactPolicy record]]
        <> [("ckeri.change-policy", scriptHash reference) | Just reference <- [recordChangePolicy record]]
        <> [("ckeri.claim-policy", scriptHash reference) | Just reference <- [recordClaimPolicy record]]

{- | The overlay of a registry: its application, state program, checkpoint validator and freshness attestation policy, each a script identifier, and, when a
burn is chosen, the attestation as an asset identifier: the policy followed by the token's name, as the graph of a transaction spells an asset. Each entity
is named by its label, which rule files join on.

The registry's state token and the token of its configuration record are named too ('registryEntities').

The two observers a conviction runs are written as identifiers of a stake script, the kind a withdrawal's account has in the graph of a transaction. No output and no carried script is accepted
for being one of them: the rules that judge those read other names.

The commitment script is the one of the release ('deriveCommitmentFamily'), which both observers are applied to; no record of a registry holds it. The rule on the scripts that run reads it, and an
output at it is not accepted by the payment rule.

The payer is written as two entities of one payment key: @signer.payer@, and an entity whose label is the whole address text the payer pays from, as the graph
of a transaction writes the address of an output (network, payment and stake part together). The reader of an overlay keeps a label and its identifiers and
drops any other property of an entity, so the address travels as a label: a rule compares it with the text of an output's address, which is how it tells the
payer's own address from the same key on another network or with another stake reference.
-}
renderOverlay :: OverlayScripts -> Maybe ByteString -> Maybe Addr -> Text
renderOverlay scripts burnTokenName payer =
    T.unlines (prefixes "urn:ckeri:overlay#" <> concatMap entity (named <> burn <> registryEntities scripts <> payerEntities))
  where
    named =
        [ (nodeOf "ckeri.application", "ckeri.application", "PaymentScript", osApplication scripts)
        , (nodeOf "ckeri.state-program", "ckeri.state-program", "PaymentScript", osStateProgram scripts)
        , (nodeOf "ckeri.checkpoint", "ckeri.checkpoint", "PaymentScript", osCheckpoint scripts)
        , (nodeOf "ckeri.freshness-attestation-policy", "ckeri.freshness-attestation-policy", "PaymentScript", osAttestationPolicy scripts)
        ]
            <> [(nodeOf label, label, "PaymentScript", hash) | (label, hash) <- osPublished scripts]
            <> [ (nodeOf label, label, "StakeScript", hash)
               | (label, hash) <- [("ckeri.enforcement-observer", osEnforcementObserver scripts), ("ckeri.entitlement-observer", osEntitlementObserver scripts)]
               ]
            <> [(nodeOf "ckeri.bounty-commitment", "ckeri.bounty-commitment", "PaymentScript", osCommitment scripts)]
    burn = [(nodeOf "signer.burn-attestation", "signer.burn-attestation", "AssetClass", osAttestationPolicy scripts <> name) | Just name <- [burnTokenName]]
    payerEntities = maybe [] payerEntitiesOf payer

{- | The overlay of a signer's own, in the layout @cwt local-overlay@ writes (cardano-wallet-tools, @docs/bundle.md@, "Local overlay"): the payer under @signer.payer@,
and the same payment key under the whole address text of the address it is on the network. A rule set package names no payer; the signer's overlay is joined to
it before the rules run, and only adds: it declares no term the package defines.
-}
renderLocalOverlay :: Network -> KeyHash Payment -> Text
renderLocalOverlay network key = T.unlines (prefixes "urn:signer:overlay#" <> concatMap entity (payerEntitiesOf (Addr network (KeyHashObj key) StakeRefNull)))

{- | The entities of the registry's two tokens, which a rule joins on to bind the configuration record it reads and the registry a request names. The state
token is written as two entities of one asset: @ckeri.registry@, and one whose label is the token's name, because a request's datum holds the policy and the
name apart and the reader of an overlay keeps only labels and identifiers. The configuration record holds the token named from the registry under the
application policy.
-}
registryEntities :: OverlayScripts -> [(Text, Text, Text, ByteString)]
registryEntities scripts =
    [ (nodeOf "ckeri.registry", "ckeri.registry", "AssetClass", stateToken)
    , (nodeOf "ckeri.registry-name", T.pack (hex (osStateTokenName scripts)), "AssetClass", stateToken)
    , (nodeOf "ckeri.registry-configuration", "ckeri.registry-configuration", "AssetClass", osApplication scripts <> osConfigurationName scripts)
    ]
  where
    stateToken = osStateProgram scripts <> osStateTokenName scripts

-- | The two entities of a payer's payment key: the label @signer.payer@, and the whole address text, as the graph of a transaction writes the address of an output. A script address names none.
payerEntitiesOf :: Addr -> [(Text, Text, Text, ByteString)]
payerEntitiesOf address = case address of
    Addr _ (KeyHashObj (KeyHash key)) _ ->
        [ (nodeOf "signer.payer", "signer.payer", "PaymentKey", hashToBytes key)
        , (nodeOf "signer.payer-address", T.pack (renderAddress address), "PaymentKey", hashToBytes key)
        ]
    _ -> []

-- | The prefixes of an overlay document, the base being the one the entities are named under.
prefixes :: Text -> [Text]
prefixes base =
    [ "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ."
    , "@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> ."
    , "@prefix : <" <> base <> "> ."
    ]

-- | The name of a node of an overlay: its label with the dots and dashes written as underscores.
nodeOf :: Text -> Text
nodeOf = T.map (\c -> if c `elem` (".-" :: String) then '_' else c)

-- | One entity and its identifier, as the layout of an overlay has them: the node, the label, the kind of the identifier and its bytes.
entity :: (Text, Text, Text, ByteString) -> [Text]
entity (node, label, leafType, bytes) =
    [ ""
    , ":" <> node <> " a cardano:Entity ;"
    , "  rdfs:label \"" <> label <> "\" ;"
    , "  cardano:hasIdentifier _:" <> node <> " ."
    , ""
    , "_:" <> node <> " a cardano:Identifier ;"
    , "  cardano:leafType \"" <> leafType <> "\" ;"
    , "  cardano:bytesHex \"" <> T.pack (hex bytes) <> "\" ."
    ]
