{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryTestSupport
Description : What the specs of the five registry commands share (#621)

The five commands run on Koios only and take Singular's typed signer. Their specs drive them over scripted chains: an opener that
hands the command a runtime over a simulated chain instead of reaching a provider. This module gives them the three things they
need in common: provider settings, a signing-key file the command can really load (the signer is opened before the opener is
reached), and the scripted node-style opener presented as the Koios opener the command takes.
-}
module Cardano.KERI.Deployment.RegistryTestSupport (
    testProvider,
    testKeyFile,
    testPayer,
    koiosStyle,
    registryScriptsOf,
) where

import Cardano.KERI.AID.Application (OutputReference)
import Cardano.KERI.Deployment.Registry (AttestedRegistry (..), RegistryScripts, RegistryTerms, deriveAttestedRegistryScripts)
import Cardano.KERI.Deployment.Script (Blueprint)

import Cardano.Crypto.DSIGN (Ed25519DSIGN, SignKeyDSIGN)
import Cardano.Crypto.DSIGN.Class (rawDeserialiseSignKeyDSIGN, rawSerialiseSignKeyDSIGN)
import Cardano.KERI.Deployment.Koios.RegistryRuntime (KoiosAccess (..))
import Cardano.KERI.Deployment.NodeSocketRuntime (KeySource (..), NodeAccess (..), RegistryOpener)
import Cardano.KERI.Deployment.Registry.Provider (Openers (..))
import Data.Aeson (Value, encode, object, (.=))
import Data.ByteArray.Encoding (Base (Base16), convertToBase)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.Maybe (fromJust)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..))
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.Wallet (Wallet (..), bech32Address, walletFromSignKey, walletSignKey)
import System.Directory (getTemporaryDirectory)
import System.FilePath ((</>))
import System.IO.Unsafe (unsafePerformIO)

-- | Provider settings of a network magic: a Koios URL no command connects to in these specs.
testProvider :: Int -> ProviderSettings
testProvider magic =
    ProviderSettings
        { providerUrl = "http://koios.invalid"
        , providerMagic = fromIntegral magic
        , providerTokenFile = Nothing
        , providerTimeDirectory = Nothing
        }

-- | The key of the spec payer: a key no other example uses as a wrong one.
payerKey :: SignKeyDSIGN Ed25519DSIGN
payerKey = fromJust (rawDeserialiseSignKeyDSIGN (BS.replicate 32 0x77))

-- | The payer's key in the shape of a key file.
envelope :: Value
envelope = envelopeOfKey payerKey

-- | A key in the shape of a key file.
envelopeOfKey :: SignKeyDSIGN Ed25519DSIGN -> Value
envelopeOfKey key =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("5820" <> B8.unpack (convertToBase Base16 (rawSerialiseSignKeyDSIGN key)))
        ]

{- | A payment signing-key file the command can load, written once for the run of the suite: a key of its own that no
other example uses as a wrong key.
-}
testKeyFile :: FilePath
testKeyFile = unsafePerformIO $ do
    directory <- getTemporaryDirectory
    let path = directory </> "ckeri-registry-spec-payment.skey"
    BL.writeFile path (encode envelope)
    pure path
{-# NOINLINE testKeyFile #-}

{- | A scripted opener of a simulated chain, presented as the Koios opener the commands take: what it is handed is the node-style
access the specs always scripted against, made from the Koios access the command built. The node field and the fold field of
the openers are never reached.
-}
koiosStyle :: RegistryOpener -> Openers
koiosStyle open =
    Openers
        { openersNode = \_ _ -> fail "a node-socket opener was reached: the registry commands run on Koios"
        , openersKoios = open . nodeAccessOf
        , openersKoiosFold = \_ _ -> fail "the fold opener was not scripted by this spec"
        }

nodeAccessOf :: KoiosAccess -> NodeAccess
nodeAccessOf access =
    NodeAccess
        { naNetworkMagic = koiosNetworkMagic access
        , naNodeSocket = ""
        , naFundingAddress = koiosFundingAddress access
        , naSigningKey = case koiosSigningKey access of
            SignerKeyFile path -> KeyFile path
            SignerVaultOpened (OpenedVault wallet) -> KeyEnvelope (envelopeOfKey (walletSignKey wallet))
            _ -> KeyFile ""
        , naTimeoutSeconds = 600
        , naNetworkTime = koiosNetworkTime access
        }

-- | The address of the spec payer on the test magic 42: the payer a command derives from 'testKeyFile'.
testPayer :: Text
testPayer = T.pack (bech32Address (walletAddr (walletFromSignKey 42 payerKey)))

{- | The scripts of the registry the seed opens, from the terms and the blueprint: the registry of a deployment, without the two policies that
publish its change attestation.
-}
registryScriptsOf :: RegistryTerms -> OutputReference -> Blueprint -> Either String RegistryScripts
registryScriptsOf terms seed blueprint = attestedScripts <$> deriveAttestedRegistryScripts terms seed blueprint
