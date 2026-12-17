{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Overlay
Description : @ckeri registry overlay@ (#749)

The overlay a signer gives the rule checker of a wallet: the cardano-ledger-rdf overlay document, in its Turtle form, that names the deployed scripts of one
registry by the hashes the chain resolves for its state token, and the attestation the signer chose to burn. Rule files join on the names written here. The
command reads the chain through the provider and writes one file; it takes no signer and submits nothing.

The Turtle form is written because the document's YAML form cannot name a token whose name is raw bytes, which an attestation's name is.
-}
module Cardano.KERI.Deployment.Registry.Command.Overlay (
    RegistryOverlaySettings (..),
    runRegistryOverlay,
    runRegistryOverlayWith,
    renderOverlay,
) where

import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..))
import Cardano.KERI.Deployment.Registry.Chain (deriveRecordedDeployment)
import Cardano.KERI.Deployment.Registry.Command.Common (
    RegistryResolver,
    hex,
    loadPrimaryBlueprint,
    productionResolver,
    renderFilesError,
    renderRefusal,
    resolveRegistryFor,
 )
import Cardano.KERI.Deployment.Registry.Files (checkFileWritable, writeFileNew)
import Cardano.KERI.Deployment.Registry.Provider (koiosReadAccessOf)
import Cardano.KERI.Deployment.Registry.Transaction.Attestation (contextOfDeployment, deriveFreshnessPolicy)
import Cardano.KERI.Deployment.Registry.Write (finishCommand, preflight, refuse, textFields)
import Cardano.KERI.Deployment.Script (ScriptArtifact (..), scriptHashBytes)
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
runRegistryOverlayWith resolver settings = finishCommand (roTrace settings) "registry overlay" $ \_ -> preflight $ do
    let out = roOverlayOut settings
    checkFileWritable out >>= either (refuse . renderFilesError) pure
    primary <- loadPrimaryBlueprint (roBlueprint settings) >>= either refuse pure
    (identity, record) <-
        resolveRegistryFor resolver "registry overlay" (roBlueprint settings) (koiosReadAccessOf (roProvider settings)) primary (roRegistry settings)
            >>= either refuse pure
    deployment <- either (refuse . ("deployment-refused: " <>) . renderRefusal) pure (deriveRecordedDeployment primary identity record)
    policy <- either (refuse . ("policy-not-derived: " <>)) pure (deriveFreshnessPolicy primary (contextOfDeployment deployment))
    let overlay = renderOverlay identity (scriptHashBytes (artifactScriptHash policy)) (roBurnAttestation settings)
    writeFileNew out (TE.encodeUtf8 overlay) >>= either (refuse . renderFilesError) pure
    pure (receipt "registry overlay" Success (textFields [("overlay", T.pack out)]))

{- | The overlay of a registry: its application, state program, checkpoint validator and freshness attestation policy, each a script identifier, and, when a
burn is chosen, the attestation as an asset identifier: the policy followed by the token's name, as the graph of a transaction spells an asset. Each entity
is named by its label, which rule files join on.
-}
renderOverlay :: ReleaseIdentity -> ByteString -> Maybe ByteString -> Text
renderOverlay identity attestationPolicy burnTokenName =
    T.unlines (prefixes <> concatMap entity (scripts <> burn))
  where
    release = riRelease identity
    prefixes =
        [ "@prefix cardano: <https://lambdasistemi.github.io/cardano-ledger-rdf/vocab/cardano#> ."
        , "@prefix rdfs: <http://www.w3.org/2000/01/rdf-schema#> ."
        , "@prefix : <urn:ckeri:overlay#> ."
        ]
    scripts =
        [ ("ckeri.application", "PaymentScript", rlApplicationPolicy release)
        , ("ckeri.state-program", "PaymentScript", rlStateProgram release)
        , ("ckeri.checkpoint", "PaymentScript", riCheckpointValidator identity)
        , ("ckeri.freshness-attestation-policy", "PaymentScript", attestationPolicy)
        ]
    burn = [("signer.burn-attestation", "AssetClass", attestationPolicy <> name) | Just name <- [burnTokenName]]
    entity (label, leafType, bytes) =
        let node = T.map (\c -> if c `elem` (".-" :: String) then '_' else c) label
         in [ ""
            , ":" <> node <> " a cardano:Entity ;"
            , "  rdfs:label \"" <> label <> "\" ;"
            , "  cardano:hasIdentifier _:" <> node <> " ."
            , ""
            , "_:" <> node <> " a cardano:Identifier ;"
            , "  cardano:leafType \"" <> leafType <> "\" ;"
            , "  cardano:bytesHex \"" <> T.pack (hex bytes) <> "\" ."
            ]
