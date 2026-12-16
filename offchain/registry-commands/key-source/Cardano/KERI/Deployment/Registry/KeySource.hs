{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.KeySource
Description : Opening the signer the registry commands sign with

@ckeri registry deploy|register|advance|fold|return@ read their signer through
Singular's flag group: the signing-key file or vault of the shared wallet
settings, or an external address with the bundle file the unsigned
transactions go to. This module opens the signer the command line named, once,
before anything is read or built, and says the payer's address: a key file's
wallet and a vault's opened wallet give theirs, an external signer gives the
address it was given. The vault and passphrase rules are those of the wallet
library, applied by Singular's opening and not restated here.

A vault's key is held in memory for the run only and shows as its address alone.
-}
module Cardano.KERI.Deployment.Registry.KeySource (
    OpenedSigner (..),
    openSigner,
    refuseTakenBundleOf,
) where

import Data.Text (Text)
import Data.Text qualified as T
import Data.Word (Word32)
import Singular.CLI.FlagGroup (Signer (..))
import Singular.CLI.Session (refuseTakenBundle)
import Singular.CLI.Session qualified as Session
import Singular.Registry.Wallet (bech32Address)

{- | An external signer.s bundle path that exists is refused before anything of the run is read, opened or written, by Singular's own failure:
'refuseTakenBundle' fails with the status of a refusal by the client (10), and the command, which runs it inside the receipt it ends in, prints it on standard output with
nothing on standard error. The channel, the format and the bytes are Singular's. The file is not touched. A key file and a vault have no bundle path.
-}
refuseTakenBundleOf :: Signer -> IO ()
refuseTakenBundleOf = \case
    SignerExternal _ bundle -> refuseTakenBundle bundle
    _ -> pure ()

-- | The signer a run signs with, opened, and the address of the payer.
data OpenedSigner = OpenedSigner
    { openedSigner :: !Signer
    -- ^ what the opener is handed: a vault is replaced by the wallet it opened
    , openedPayer :: !Text
    -- ^ the payer's address
    }

{- | Open the signer for a network magic, by Singular's own opening: a key file is read as the signing key of the shared settings, a vault is opened by
the wallet library into the wallet its key derives, an external address is checked to be a payment-key address and stays as given. The refusal is
the sentence Singular gives, carrying no secret. Nothing is written.
-}
openSigner :: Word32 -> Signer -> IO (Either String OpenedSigner)
openSigner magic signer =
    fmap (\(opened, address) -> OpenedSigner opened (T.pack (bech32Address address))) <$> Session.openSigner magic signer
