{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryGenerationRoutingSpec
Description : the generation a registry command works over is the chain's, through the one blueprint the command runs (#621, A-131, A-133)

A registry is named by its state token; the generation it was deployed in is read from the chain by the derivation, over the blueprint given with
@--blueprint@ and nothing else. The earlier form of the commands chose between two blueprints by the generation a record file named, and a second
candidate came from the environment (@CKERI_ATTESTED_BLUEPRINT@); that second candidate is retired (A-133): a guess the chain does not need.

The worlds here are registries really deployed on a mock chain, one of each generation, and each of the four commands is run whole over what that chain
answers through the real derivation (no resolver stands for the generation):

* a registry over a blueprint that derives its state policy proceeds: the command asks for the provider;
* a registry over a blueprint that does not is refused by name, with nothing submitted and the provider never asked, whichever the environment holds.
-}
module Cardano.KERI.Deployment.RegistryGenerationRoutingSpec (spec) where

import Cardano.KERI.Deployment.Registry.Command.Common (resolverOverAccess)
import Cardano.KERI.Deployment.RegistryDerivationSpec (Ran (..), commands, ranSaid)
import Cardano.KERI.Deployment.RegistryTokenFixture (releaseWorld, worldDerivationAccess)
import Control.Exception (bracket)
import Control.Monad (forM_)
import Data.List (isInfixOf)
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import System.Environment (getEnv, lookupEnv, setEnv, unsetEnv)
import Test.Hspec

-- | The variable the retired fallback read: the commands must not read it, whatever it holds.
retired :: String
retired = "CKERI_ATTESTED_BLUEPRINT"

withRetiredVariable :: Maybe FilePath -> IO a -> IO a
withRetiredVariable value action =
    bracket (lookupEnv retired) (maybe (unsetEnv retired) (setEnv retired)) $ \_ -> do
        maybe (unsetEnv retired) (setEnv retired) value
        action

-- | The generations a registry is deployed in: its name, the variable of its own blueprint and of the other generation's.
data Generation = Generation
    { genName :: String
    , genOwn :: String
    , genOther :: String
    }

generations :: [Generation]
generations =
    [ Generation "deployed" "KERI_CHECKPOINT_BLUEPRINT" "KERI_ATTESTED_BLUEPRINT"
    , Generation "attested" "KERI_ATTESTED_BLUEPRINT" "KERI_CHECKPOINT_BLUEPRINT"
    ]

spec :: Spec
spec = describe "the generation of a registry is the chain's" $
    forM_ commands $ \(operation, run) -> describe operation $
        forM_ generations $ \generation -> do
            it ("a registry of the " <> genName generation <> " generation over a blueprint that derives its state policy proceeds, and the retired variable changes nothing") $
                forM_ ([Nothing, Just "/nonexistent/other-blueprint.json"] :: [Maybe FilePath]) $ \variable -> do
                    ran <- withRetiredVariable variable $ do
                        world <- releaseWorld Nothing (genOwn generation)
                        chain <- worldDerivationAccess world
                        own <- getEnv (genOwn generation)
                        run (resolverOverAccess chain) world own
                    (variable, "registry-predates-attestation" `isInfixOf` ranSaid ran) `shouldBe` (variable, False)
                    (variable, retired `isInfixOf` ranSaid ran) `shouldBe` (variable, False)
                    (variable, ranOpened ran) `shouldBe` (variable, 1)
            it ("a registry of the " <> genName generation <> " generation over the other generation's blueprint is refused by name, and the retired variable does not rescue it") $
                forM_ [False, True] $ \rescue -> do
                    ran <- do
                        world <- releaseWorld Nothing (genOwn generation)
                        chain <- worldDerivationAccess world
                        other <- getEnv (genOther generation)
                        own <- getEnv (genOwn generation)
                        -- the variable names the blueprint the registry does derive from: the rescue the earlier commands performed
                        withRetiredVariable (if rescue then Just own else Nothing) (run (resolverOverAccess chain) world other)
                    (rescue, ranCode ran) `shouldBe` (rescue, exitCodeOf ClientRefusal)
                    (rescue, "registry-predates-attestation" `isInfixOf` ranSaid ran) `shouldBe` (rescue, True)
                    (rescue, ranOpened ran) `shouldBe` (rescue, 0)
