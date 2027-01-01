{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.BlueprintAlteration
Description : a blueprint with one thing wrong, for the examples that must refuse it

The blueprint of these sources is read as a JSON document, altered, and read again: every program stays as it was, so a
refusal is about what the file says beside them.
-}
module Cardano.KERI.Deployment.BlueprintAlteration (
    alteredBlueprint,
    checkpointSpend,
    redeemerSchema,
    onCheckpointSpend,
    danglingReference,
    atKey,
    onList,
    titleOf,
    withoutKey,
) where

import Cardano.KERI.Deployment.Script (Blueprint)
import Control.Monad (when)
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Foldable (toList)
import Data.Text (Text)
import System.Environment (getEnv)

-- | The blueprint of these sources after an alteration, which must change something.
alteredBlueprint :: (Aeson.Value -> Aeson.Value) -> IO Blueprint
alteredBlueprint alteration = do
    document <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= Aeson.eitherDecodeFileStrict' >>= either fail pure
    when (alteration document == document) $ fail "the alteration changed nothing"
    case Aeson.fromJSON (alteration document) of
        Aeson.Success blueprint -> pure blueprint
        Aeson.Error why -> fail why

-- | The validator whose redeemer says which rotation refutes a claim.
checkpointSpend :: Text
checkpointSpend = "checkpoint_register.checkpoint_register.spend"

-- | The checkpoint's spend with another schema for its redeemer.
redeemerSchema :: Aeson.Value -> Aeson.Value -> Aeson.Value
redeemerSchema schema = onCheckpointSpend (atKey "redeemer" (atKey "schema" (const schema)))

-- | An alteration of the checkpoint's spend alone.
onCheckpointSpend :: (Aeson.Value -> Aeson.Value) -> Aeson.Value -> Aeson.Value
onCheckpointSpend f = atKey "validators" (onList (map (\v -> if titleOf v == Just checkpointSpend then f v else v)))

-- | The checkpoint's redeemer pointing at a definition the blueprint does not have.
danglingReference :: Aeson.Value -> Aeson.Value
danglingReference = redeemerSchema (Aeson.object [("$ref", "#/definitions/checkpoint_register~1Gone")])

atKey :: Text -> (Aeson.Value -> Aeson.Value) -> Aeson.Value -> Aeson.Value
atKey key f = \case
    Aeson.Object fields -> Aeson.Object (KeyMap.mapWithKey (\k v -> if k == Key.fromText key then f v else v) fields)
    other -> other

withoutKey :: Text -> Aeson.Value -> Aeson.Value
withoutKey key = \case
    Aeson.Object fields -> Aeson.Object (KeyMap.delete (Key.fromText key) fields)
    other -> other

onList :: ([Aeson.Value] -> [Aeson.Value]) -> Aeson.Value -> Aeson.Value
onList f = \case
    Aeson.Array entries -> Aeson.toJSON (f (toList entries))
    other -> other

titleOf :: Aeson.Value -> Maybe Text
titleOf = \case
    Aeson.Object fields | Just (Aeson.String title) <- KeyMap.lookup "title" fields -> Just title
    _ -> Nothing
