{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryKeySource
Description : Opening the signer the registry commands sign with

@ckeri registry deploy|register|advance|fold|return@ read their signer through
Singular's flag group: a payment signing-key file, a wallet vault with the
descriptor its passphrase is read from, or an external address with the bundle
file the unsigned transactions go to. This module opens the signer the command
line named, once, before anything is read or built, and says the payer's address:
a key file's wallet and a vault's opened wallet give theirs, an external signer
gives the address it was given. The vault and passphrase rules are those of the
@singular@ command line, read from its modules and not restated here.

A vault's key is held in memory for the run only and shows as its address alone.
-}
module Cardano.KERI.Deployment.RegistryKeySource (
    OpenedSigner (..),
    SignerRefusal (..),
    renderSignerRefusal,
    openSigner,
    refuseTakenBundleOf,
) where

import Control.Exception (SomeException, throwIO, try)
import Control.Tracer (nullTracer)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word32)
import Singular.CLI.Failure (CommandFailure (..))
import Singular.CLI.Finish (finish)
import Singular.CLI.FlagGroup (OpenedVault (..), Signer (..), signerAddress)
import Singular.CLI.Passphrase (
    Confirmation (AskOnce),
    PassphraseRefusal,
    PassphraseSource (..),
    readPassphrase,
    renderPassphraseRefusal,
    sourceFor,
 )
import Singular.CLI.Session (refuseTakenBundle)
import Singular.CLI.Vault (
    VaultRefusal (..),
    openVault,
    readVaultFile,
    renderVaultRefusal,
 )
import Singular.Registry.Wallet (Wallet (..), bech32Address, loadWallet, walletFromSignKey)
import System.Exit (exitWith)

{- | An external signer's bundle path that exists is refused before anything of the run is read, opened or written, by Singular's own failure path:
'refuseTakenBundle' fails, and 'finish' turns the failure into the receipt on standard output and the status of its class (10, a refusal by the
client), with nothing on standard error. The channel, the format and the bytes are Singular's. The file is not touched. A key file and a vault have
no bundle path.
-}
refuseTakenBundleOf :: Text -> Signer -> IO ()
refuseTakenBundleOf command = \case
    SignerExternal _ bundle ->
        try @CommandFailure (refuseTakenBundle bundle) >>= \case
            Left failure -> finish nullTracer command Nothing (throwIO failure) >>= exitWith
            Right () -> pure ()
    _ -> pure ()

-- | The signer a run signs with, opened, and the address of the payer.
data OpenedSigner = OpenedSigner
    { openedSigner :: !Signer
    -- ^ what the opener is handed: a vault is replaced by the wallet it opened
    , openedPayer :: !Text
    -- ^ the payer's address
    }

-- | Why the signer could not be opened, before a transaction exists.
data SignerRefusal
    = -- | the signing-key file could not be read as a payment key
      KeyFileUnusable FilePath String
    | -- | the external address is not a payment-key address
      ExternalAddressRefused String
    | -- | a vault, and nothing to read its passphrase from
      VaultWithoutPassphrase
    | -- | the passphrase could not be taken: Singular's refusal
      PassphraseRefused PassphraseRefusal
    | -- | the vault could not be read or opened: Singular's refusal
      VaultRefused VaultRefusal
    deriving stock (Eq, Show)

{- | The refusal as one line, carrying no secret. What belongs to the vault and to the
passphrase is said as the @singular@ modules say it.
-}
renderSignerRefusal :: SignerRefusal -> String
renderSignerRefusal = \case
    KeyFileUnusable path why -> "key-file-unusable: " <> path <> ": " <> why
    ExternalAddressRefused why -> why
    VaultWithoutPassphrase ->
        "vault-without-passphrase: --vault needs --passphrase-fd, or SINGULAR_PASSPHRASE on a development network"
    PassphraseRefused refusal -> renderPassphraseRefusal refusal
    VaultRefused refusal -> renderVaultRefusal refusal

{- | Open the signer for a network magic. A key file is loaded as a wallet (its
address is the payer's) and stays the key-file signer; a vault is opened into the
wallet its key derives; an external address is checked to be a payment-key address and
stays as given. Nothing is written.
-}
openSigner :: Word32 -> Signer -> IO (Either SignerRefusal OpenedSigner)
openSigner magic = \case
    signer@(SignerKeyFile path) ->
        try @SomeException (loadWallet magic path) >>= \case
            Left why -> refuse (KeyFileUnusable path (firstLine (show why)))
            Right wallet -> pure (Right (OpenedSigner signer (payerOf wallet)))
    signer@(SignerExternal address _) ->
        pure $ case signerAddress address of
            Left why -> Left (ExternalAddressRefused why)
            Right _ -> Right (OpenedSigner signer address)
    SignerVault vault descriptor ->
        sourceFor magic descriptor >>= \case
            Left refusal -> refuse (PassphraseRefused refusal)
            Right PassphraseTerminal -> refuse VaultWithoutPassphrase
            Right source -> openVaultWith source vault
    signer@(SignerVaultOpened (OpenedVault wallet)) ->
        pure (Right (OpenedSigner signer (payerOf wallet)))
  where
    refuse = pure . Left
    payerOf wallet = T.pack (bech32Address (walletAddr wallet))
    firstLine = takeWhile (/= '\n')
    openVaultWith source vault =
        readVaultFile vault >>= \case
            Left refusal -> refuse (VaultRefused refusal)
            Right bytes ->
                readPassphrase AskOnce source >>= \case
                    Left refusal -> refuse (PassphraseRefused refusal)
                    Right passphrase -> pure $ case openVault passphrase bytes of
                        Left refusal -> Left (VaultRefused refusal)
                        Right key ->
                            let wallet = walletFromSignKey magic key
                             in Right (OpenedSigner (SignerVaultOpened (OpenedVault wallet)) (payerOf wallet))
