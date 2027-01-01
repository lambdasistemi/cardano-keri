{- |
Module      : Cardano.KERI.Deployment.Registry.Command.Claim
Description : the registry claim command

@ckeri registry claim@: open a claim on a checkpoint, over the builders' 'openClaim'.
-}
module Cardano.KERI.Deployment.Registry.Command.Claim (
    RegistryClaimSettings (..),
    runRegistryClaimAsking,
) where

import Cardano.KERI.Deployment.Registry.Command.Advance (RegistryAdvanceSettings)
import Cardano.KERI.Deployment.Registry.Command.Common (RegistryResolver, RegistryWriter)
import Cardano.KERI.Deployment.Registry.Command.Register (Asking)

-- | What the command line gives the command.
data RegistryClaimSettings = RegistryClaimSettings
    { rcRotation :: !RegistryAdvanceSettings
    -- ^ the registry, the chain, the signer, the identifier and the export
    , rcYes :: !Bool
    -- ^ open the claim without the question
    }

-- | The command with the person it asks. Not written yet.
runRegistryClaimAsking :: Asking -> RegistryResolver -> RegistryWriter -> RegistryClaimSettings -> IO ()
runRegistryClaimAsking _ _ _ _ = fail "registry claim is not written"
