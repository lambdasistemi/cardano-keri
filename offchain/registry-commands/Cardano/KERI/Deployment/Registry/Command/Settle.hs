{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Settle
Description : the registry settle command

@ckeri registry settle@: settle a claim nobody refuted, over the builders' 'settleClaim'.
-}
module Cardano.KERI.Deployment.Registry.Command.Settle (
    RegistrySettleSettings (..),
    runRegistrySettleWith,
) where

import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter)
import Data.Text (Text)
import Singular.CLI.FlagGroup (Signer)
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.LedgerProvider (Asset)
import Singular.Registry.ProviderSettings (ProviderSettings)

-- | What the command line gives the command.
data RegistrySettleSettings = RegistrySettleSettings
    { rsBlueprint :: !FilePath
    , rsProvider :: !ProviderSettings
    , rsSigner :: !Signer
    , rsConfirmTimeout :: !(Maybe Int)
    , rsTrace :: !TraceRequest
    , rsRegistry :: !Asset
    , rsAid :: !Text
    -- ^ the identifier whose claim is settled
    }
    deriving stock (Show, Eq)

-- | The command with the resolver and the write it is given. Not written yet.
runRegistrySettleWith :: RegistryResolver -> RegistryWriter -> RegistrySettleSettings -> IO ()
runRegistrySettleWith _ _ _ = fail "registry settle is not written"
