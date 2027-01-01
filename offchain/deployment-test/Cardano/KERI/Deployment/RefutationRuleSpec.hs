{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RefutationRuleSpec
Description : which rotation refutes a claim, read from a blueprint

'refutationRule' reads the rule from the actions a blueprint lists for its checkpoint. The blueprint of release 0.15.0,
as it is packaged (merged with the state validator), publishes plain data there and has the rule of the claimed rotation
or one below it. The reader is judged on altered copies of the blueprint of these sources, whose checkpoint lists its
actions: a redeemer it cannot read is an error that names the validator, never a rule.
-}
module Cardano.KERI.Deployment.RefutationRuleSpec (spec) where

import Cardano.KERI.Deployment.Script (RefutationRule (..), loadBlueprint, refutationRule)
import Control.Monad (forM_, when)
import Data.Aeson qualified as Aeson
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Foldable (toList)
import Data.Text (Text)
import Data.Text qualified as T
import System.Environment (getEnv)
import Test.Hspec

-- | The environment variable of the blueprint of release 0.15.0.
releasedBlueprint :: String
releasedBlueprint = "KERI_RELEASED_BLUEPRINT"

-- | The environment variable of the blueprint of these sources.
currentBlueprint :: String
currentBlueprint = "KERI_ATTESTED_BLUEPRINT"

spec :: Spec
spec = describe "which rotation refutes a claim, read from the blueprint a registry is deployed from" $ do
    it "is the claimed rotation or one below it for the blueprint of release 0.15.0" $
        (refutationRule <$> (getEnv releasedBlueprint >>= loadBlueprint >>= either fail pure))
            `shouldReturn` Right ClaimedRotationOrEarlier
    readerSpec

readerSpec :: Spec
readerSpec = describe "the actions the checkpoint's spend lists" $ do
    it "read as the rule of release 0.15.0 once the list holds the action of an earlier rotation" $
        altered (actions (<> [constructor "RefuteEarlier"])) `shouldReturn` Right ClaimedRotationOrEarlier
    forM_ unreadable $ \(what, alteration, reason) ->
        it ("is refused for " <> what <> ", naming the validator, and no rule is read") $
            altered alteration >>= \case
                Right rule -> expectationFailure ("read " <> show rule)
                Left why -> do
                    why `shouldContain` T.unpack checkpointSpend
                    why `shouldContain` reason
  where
    unreadable :: [(String, Aeson.Value -> Aeson.Value, String)]
    unreadable =
        [ ("a reference that leads nowhere", redeemerSchema (Aeson.object [("$ref", "#/definitions/checkpoint_register~1Gone")]), "does not define")
        , ("an empty list of actions", actions (const []), "lists no action")
        , ("a list without Advance", actions (filter ((/= Just "Advance") . titleOf)), "lists no Advance")
        , ("a schema of another form", redeemerSchema (Aeson.object [("dataType", "integer")]), "neither plain Data")
        , ("an action without a name", actions (const [Aeson.object [("dataType", "constructor")]]), "not a named constructor")
        , ("a checkpoint that publishes no redeemer", onCheckpointSpend (withoutKey "redeemer"), "publishes no redeemer schema")
        , ("a blueprint without the checkpoint's spend", atKey "validators" (onList (filter ((/= Just checkpointSpend) . titleOf))), "no such validator")
        ]
    altered :: (Aeson.Value -> Aeson.Value) -> IO (Either String RefutationRule)
    altered alteration = do
        document <- getEnv currentBlueprint >>= Aeson.eitherDecodeFileStrict' >>= either fail pure
        when (alteration document == document) $ fail "the alteration changed nothing"
        case Aeson.fromJSON (alteration document) of
            Aeson.Success blueprint -> pure (refutationRule blueprint)
            Aeson.Error why -> fail why
    checkpointSpend = "checkpoint_register.checkpoint_register.spend" :: Text
    actions f = atKey "definitions" (atKey "checkpoint_register/SpendRedeemer" (atKey "anyOf" (onList f)))
    redeemerSchema schema = onCheckpointSpend (atKey "redeemer" (atKey "schema" (const schema)))
    onCheckpointSpend f = atKey "validators" (onList (map (\v -> if titleOf v == Just checkpointSpend then f v else v)))
    constructor :: Text -> Aeson.Value
    constructor name = Aeson.object [("title", Aeson.String name), ("dataType", "constructor")]
    titleOf :: Aeson.Value -> Maybe Text
    titleOf = \case
        Aeson.Object fields | Just (Aeson.String title) <- KeyMap.lookup "title" fields -> Just title
        _ -> Nothing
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
