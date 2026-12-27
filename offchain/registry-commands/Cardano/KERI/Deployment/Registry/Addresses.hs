{-# LANGUAGE LambdaCase #-}
{-# LANGUAGE ScopedTypeVariables #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Addresses
Description : No user, password, query or fragment of an address is repeated

A provider's address, with its user, password, query and fragment, can be pasted where ckeri asks for anything else: a file,
a name, a variable. What ckeri says goes through this module, which shows such an address as Singular shows one.
-}
module Cardano.KERI.Deployment.Registry.Addresses (
    refusedAsAddress,
    optionAndWord,
    shownArgument,
    withoutSecrets,
    hidingAddresses,
    sayingNoAddress,
) where

import Control.Exception (IOException, SomeException, catch, fromException, throwIO, toException)
import Data.Aeson (Value (..))
import Data.Char (isAlphaNum, isSpace, toLower)
import Data.List (isInfixOf, isPrefixOf, sortOn, stripPrefix)
import Data.Maybe (fromMaybe)
import Data.Ord (Down (..))
import Data.Text qualified as T
import Singular.CLI.Failure (CommandFailure (..), failWith, markedLike, reportedOf)
import Singular.CLI.Receipt (OutcomeClass (..))
import Singular.Registry.ProviderAddress (shownWord)
import System.Directory (doesPathExist)
import System.Environment (getArgs, getEnvironment)
import System.FilePath (takeDirectory, (</>))

{- | Whether a word carries the scheme of an address: @:\/\/@ in it, or @http:\/@ or @https:\/@ at its start, in any case. Such a word is no name of a file a
person meant, whatever has it for a name.
-}
hasScheme :: String -> Bool
hasScheme name = "://" `isInfixOf` name || any (`isPrefixOf` map toLower name) ["http:/", "https:/"]

{- | Whether a word has a user and a password before an at sign, which no slash parts, as an address pasted without its scheme has. An ordinary name can have
that shape too.
-}
hasUserAndPassword :: String -> Bool
hasUserAndPassword name = not (null host) && ':' `elem` user && '/' `notElem` user
  where
    word = dropWhile isSpace name
    (user, host) = break (== '@') (fromMaybe word (stripPrefix "//" word))

-- | Whether a word may hold what an address holds in secret, so that what is said of it is hidden.
isAddress :: String -> Bool
isAddress name = hasScheme name || hasUserAndPassword name

{- | Whether a name given in a folder for a settings file is refused as an address: with a scheme always, and with a user and a password alone only where
no file there has the name, so that every name of a file that was read before is still read.
-}
refusedAsAddress :: FilePath -> FilePath -> IO Bool
refusedAsAddress folder name
    | hasScheme name = pure True
    | hasUserAndPassword name = not <$> doesPathExist (folder </> name)
    | otherwise = pure False

{- | An argument as the option it opens with and the word it holds. An option's name holds letters, digits and dashes only: of @--name=value@ the word
is the value, and of any other argument behind dashes it is all that follows them.
-}
optionAndWord :: String -> (String, String)
optionAndWord argument = case span (== '-') argument of
    ("", _) -> ("", argument)
    (dashes, rest) -> case break (== '=') rest of
        (name, '=' : value) | all (\letter -> isAlphaNum letter || letter == '-') name -> (dashes <> name <> "=", value)
        _ -> (dashes, rest)

-- | An argument as it may be repeated: its word as 'shownWord' shows it, behind its option.
shownArgument :: String -> String
shownArgument argument = let (option, word) = optionAndWord argument in option <> shownWord word

{- | A refusal's text with every word of the command line that 'shownWord' does not show as typed replaced by what it shows, so that no user, password,
query or fragment of an address is repeated. A reader of the line takes what stands before @=@ behind dashes for a name and repeats it alone, so that
part of such a word is replaced too.
-}
withoutSecrets :: [String] -> String -> String
withoutSecrets args said = foldl shown said (sortOn (Down . length . fst) (concatMap (secretsOf . optionAndWord) args))
  where
    shown text (part, as) = T.unpack (T.replace (T.pack part) (T.pack as) (T.pack text))
    secretsOf (option, word) =
        [(part, shownWord word) | shownWord word /= word, part <- word : [takeWhile (/= '=') word | option `elem` ["-", "--"]]]

{- | A text without the secret parts of an address given on the line, or held by a variable of ckeri, of Singular or of the
wallet, in the folders a path reads in it too. Every other word, an ordinary path with an at sign among them, stays.
-}
hidingAddresses :: [(String, String)] -> [String] -> String -> String
hidingAddresses environment args = withoutSecrets (concatMap parts (filter isAddress given))
  where
    given =
        map (snd . optionAndWord) args
            <> [value | (name, value) <- environment, any (`isPrefixOf` name) ["CKERI_", "CWT_", "SINGULAR_"]]
    parts word = [part | part <- takeWhile isAddress (iterate takeDirectory word), any (`elem` ("@?#" :: String)) part]

{- | Run the body of a command, saying its failure without those parts: the reason and every text of its fields. Its class, and
whether it was already reported, stay.
-}
sayingNoAddress :: IO a -> IO a
sayingNoAddress body =
    body `catch` \(thrown :: SomeException) -> do
        hidden <- hidingAddresses <$> getEnvironment <*> getArgs
        case fromException thrown of
            Just (CommandFailure outcome why fields) ->
                throwIO . markedLike (fst (reportedOf thrown)) . toException $
                    CommandFailure outcome (hidden why) (map (fmap (hiddenIn hidden)) fields)
            Nothing
                | Just (failure :: IOException) <- fromException thrown
                , said <- show failure
                , hidden said /= said ->
                    failWith ClientRefusal (hidden said)
                | otherwise -> throwIO thrown
  where
    hiddenIn hidden = \case
        String text -> String (T.pack (hidden (T.unpack text)))
        Array items -> Array (fmap (hiddenIn hidden) items)
        Object keys -> Object (fmap (hiddenIn hidden) keys)
        value -> value
