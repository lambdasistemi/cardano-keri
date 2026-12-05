{- |
Module      : Cardano.KERI.Deployment.Registration
Description : The Plutus data JSON codec the endpoint-board transactions read their datums with

The historical V1 registration this module built (premint and register, #181) was removed with the
V1 commands (#622). The endpoint-board transactions still read and write their datums through the two
codec functions below, which live in "Cardano.KERI.ChainQuery.PlutusJson".
-}
module Cardano.KERI.Deployment.Registration (
    plutusDataJson,
    plutusDataFromJson,
) where

import Cardano.KERI.ChainQuery.PlutusJson (plutusDataFromJson, plutusDataJson)
