{-# LANGUAGE AllowAmbiguousTypes #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.LedgerRefusal
Description : a refusal of the ledger, said by the names of its failures

Singular's write gives a submission the ledger refused one reason: the step, and the whole answer of the provider quoted. The answer is
long, and the failures are words inside it. A command says those names in its one line and keeps the answer whole beside it.
-}
module Cardano.KERI.Deployment.Registry.LedgerRefusal (
    ledgerFailureNames,
    refusedForFailures,
    namingRefusal,
    namingLedgerRefusals,
) where

import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Rules (
    ConwayCertPredFailure,
    ConwayCertsPredFailure,
    ConwayDelegPredFailure,
    ConwayGovCertPredFailure,
    ConwayGovPredFailure,
    ConwayLedgerPredFailure,
    ConwayUtxoPredFailure,
    ConwayUtxosPredFailure,
    ConwayUtxowPredFailure,
 )
import Control.Applicative ((<|>))
import Control.Exception (SomeException, catchJust, fromException, throwIO, toException)
import Data.Aeson (Value (..), decodeStrict')
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Char (isAlphaNum, isSpace)
import Data.Foldable (toList)
import Data.Kind (Type)
import Data.List (isSuffixOf, nub)
import Data.Maybe (listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding qualified as TE
import GHC.Generics (C1, Constructor, D1, Generic (Rep), conName, (:+:))
import Singular.CLI.Failure (CommandFailure (..), markedLike, reportedOf)
import Singular.CLI.Receipt (OutcomeClass (..))

{- | Run a command's body, saying a stop of the ledger's refusal as 'namingRefusal' says it; its class, and whether it was already
reported, stay. Every other stop passes as it was.
-}
namingLedgerRefusals :: IO a -> IO a
namingLedgerRefusals body =
    catchJust commandFailure body $ \(thrown, failure) ->
        throwIO (markedLike (fst (reportedOf thrown)) (toException (namingRefusal failure)))
  where
    commandFailure (thrown :: SomeException) = (,) thrown <$> fromException thrown

{- | A stop of the ledger's refusal, said again by the names of the ledger's failures, or as naming none that is known, with the whole
answer under @ledger-answer@. Singular says it in one of two ways: a transaction sent as it was built gives the step and the whole answer
quoted in the reason; a bundle signed from a vault and sent together gives the transaction in the reason and the answer in its row of
@submissions@. What follows either, such as a journal that could not be written, is kept. A stop of any other class is unchanged,
whatever words its reason holds.
-}
namingRefusal :: CommandFailure -> CommandFailure
namingRefusal failure@(CommandFailure LedgerRefusal why fields) = case sentAsBuilt <|> sentTogether of
    Just (subject, answer, rest) ->
        CommandFailure
            LedgerRefusal
            ( T.unpack
                ( subject
                    <> " "
                    <> refusedForFailures (ledgerFailureNames answer)
                    <> "; the whole answer is under ledger-answer in this receipt"
                    <> rest
                )
            )
            (fields <> [("ledger-answer", String answer)])
    Nothing -> failure
  where
    sentAsBuilt = do
        (subject, quoted) <- around " refused by the node: "
        (answer, rest) <- listToMaybe (reads (T.unpack quoted))
        pure (subject, answer, T.pack rest)
    sentTogether = do
        (subject, rest) <- around " was refused by the ledger"
        answer <-
            listToMaybe
                [ said
                | ("submissions", Array rows) <- fields
                , Object row <- toList rows
                , Just (String said) <- [KeyMap.lookup "ledgerAnswer" row]
                ]
        pure (subject, answer, rest)
    around marker = do
        let (before, from) = T.breakOn marker (T.pack why)
        (,) before <$> T.stripPrefix marker from
namingRefusal other = other

{- | How a refusal of the ledger is said: by the names of its failures, or that its answer names none that is known. The provider is what
refused, as in every report of a command.
-}
refusedForFailures :: [Text] -> Text
refusedForFailures = \case
    [] -> "refused by the provider for the ledger, whose answer names no failure known to ckeri"
    names -> "refused by the provider for the ledger's failures " <> T.intercalate ", " names

{- | The ledger's failures named in its answer, each once, in the order the answer gives them: the failures of the Conway ledger, and,
for one that only wraps the failure of a rule below it, the failure it wraps. Nothing quoted in the answer gives a name.
-}
ledgerFailureNames :: Text -> [Text]
ledgerFailureNames = nub . map T.pack . concatMap (failures . wordsAndBrackets . T.unpack) . nodeWords
  where
    failures = \case
        [] -> []
        word : after
            | word `elem` ledgerFailures, (name, rest) <- innermost word after -> name : failures rest
            | otherwise -> failures after
    innermost name after
        | "Failure" `isSuffixOf` name
        , below : rest <- dropWhile (== "(") after
        , below `elem` ruleFailures =
            innermost below rest
        | otherwise = (name, after)

{- | The node's words in an answer: the answer itself, or, when a submission service answered in JSON, the texts it holds under
@contents@ and @error@, which is where the service puts them.
-}
nodeWords :: Text -> [Text]
nodeWords answer = maybe [answer] texts (decodeStrict' (TE.encodeUtf8 answer))
  where
    texts = \case
        String text -> [text]
        Array each -> concatMap texts each
        Object fields -> concat [texts value | key <- ["contents", "error"], Just value <- [KeyMap.lookup key fields]]
        _ -> []

-- | The words and brackets of the node's words. A quoted text is one mark, whatever it holds.
wordsAndBrackets :: String -> [String]
wordsAndBrackets = \case
    [] -> []
    '"' : rest -> "\"" : wordsAndBrackets (afterQuote rest)
    character : rest
        | isSpace character -> wordsAndBrackets rest
        | inWord character, (more, after) <- span inWord rest -> (character : more) : wordsAndBrackets after
        | otherwise -> [character] : wordsAndBrackets rest
  where
    inWord character = isAlphaNum character || character `elem` ("_'" :: String)
    afterQuote = \case
        '\\' : _ : rest -> afterQuote rest
        '"' : rest -> rest
        _ : rest -> afterQuote rest
        [] -> []

-- | The failures of the Conway ledger rule.
ledgerFailures :: [String]
ledgerFailures = constructorsOf @(Rep (ConwayLedgerPredFailure ConwayEra))

{- | The failures of the ledger rule and of the rules below it, read from the ledger's own types, whose constructors are the names it
prints. A stake pool's failures are not among them: their wrapper is what is named, and no command registers a pool.
-}
ruleFailures :: [String]
ruleFailures =
    ledgerFailures
        <> constructorsOf @(Rep (ConwayUtxowPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayUtxoPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayUtxosPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayCertsPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayCertPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayDelegPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayGovCertPredFailure ConwayEra))
        <> constructorsOf @(Rep (ConwayGovPredFailure ConwayEra))

-- | The names of a data type's constructors, from its generic representation.
class Constructors (representation :: Type -> Type) where
    constructorsOf :: [String]

instance (Constructors f) => Constructors (D1 meta f) where
    constructorsOf = constructorsOf @f

instance (Constructors f, Constructors g) => Constructors (f :+: g) where
    constructorsOf = constructorsOf @f <> constructorsOf @g

instance (Constructor meta) => Constructors (C1 meta f) where
    constructorsOf = [conName (undefined :: C1 meta f ())]
