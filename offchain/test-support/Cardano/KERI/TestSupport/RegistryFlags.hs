{- |
Module      : Cardano.KERI.TestSupport.RegistryFlags
Description : The flags the reader of a registry command accepts, derived from the reader

The examples that show a registry command's help lists every flag the command takes need that list, and it must not be a list kept by hand: it is
asked of the reader. Every flag the reader knows (its valued flags and its switches) is put alone on a line of the command, and the reader says
whether it accepts it for that command or refuses it by name as not accepted.
-}
module Cardano.KERI.TestSupport.RegistryFlags (
    acceptedFlags,
) where

import Cardano.KERI.Deployment.Registry.Command.Line (Verb (..), ckeriBinary, readRegistryLine, verbGroup, verbName)
import Data.List (isInfixOf)
import Singular.CLI.Command (InvocationBinary (..), renderCLIError)

{- | The flags of the reader that the command takes, in the reader's own spelling. @--version@ is left out: it is a request for the identity line,
answered before the command is read, not a setting of the command. @--preview@ is left out by name: the reader takes it and no command honours it
(Singular's write has no preview; it is a follow-up of the registry command line, recorded as accepted and ignored), so the help does not list it.
-}
acceptedFlags :: Verb -> [String]
acceptedFlags verb =
    [ flag
    | (flag, value) <- [(flag, ["x"]) | flag <- binaryValued ckeriBinary] <> [(flag, []) | flag <- binarySwitches ckeriBinary]
    , flag `notElem` ["--version", "--preview"]
    , takes ([verbGroup verb, verbName verb, flag] <> value)
    ]
  where
    takes line = case readRegistryLine line of
        Left err -> not (("is not accepted by " <> verbGroup verb <> " ") `isInfixOf` renderCLIError err)
        Right _ -> True
