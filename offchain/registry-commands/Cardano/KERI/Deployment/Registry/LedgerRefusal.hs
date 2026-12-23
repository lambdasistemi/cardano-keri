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

import Control.Applicative ((<|>))
import Control.Exception (SomeException, catchJust, fromException, throwIO, toException)
import Data.Aeson (Value (..))
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Char (isAlphaNum, isUpper)
import Data.Foldable (toList)
import Data.List (nub)
import Data.Maybe (listToMaybe)
import Data.Text (Text)
import Data.Text qualified as T
import Singular.CLI.Failure (CommandFailure (..), markedLike, reportedOf)

{- | Run a command's body, saying a stop of the ledger's refusal as 'namingRefusal' says it; its class, and whether it was already
reported, stay. Every other stop passes as it was.
-}
namingLedgerRefusals :: IO a -> IO a
namingLedgerRefusals body =
    catchJust commandFailure body $ \(thrown, failure) ->
        throwIO (markedLike (fst (reportedOf thrown)) (toException (namingRefusal failure)))
  where
    commandFailure (thrown :: SomeException) = (,) thrown <$> fromException thrown

{- | A stop that says a submission was refused, said again by the names of the ledger's failures, with the whole answer under
@ledger-answer@. Singular says it in one of two ways: a transaction sent as it was built gives the step and the whole answer quoted
in the reason; a bundle signed from a vault and sent together gives the transaction in the reason and the answer in its row of
@submissions@. What follows either, such as a journal that could not be written, is kept. An answer in which no
failure of the ledger is found, and any other stop, are unchanged.
-}
namingRefusal :: CommandFailure -> CommandFailure
namingRefusal failure@(CommandFailure outcome why fields) = case sentAsBuilt <|> sentTogether of
    Just (subject, answer, rest)
        | names@(_ : _) <- ledgerFailureNames answer ->
            CommandFailure
                outcome
                (T.unpack (subject <> " " <> refusedForFailures names <> "; the whole answer is under ledger-answer in this receipt" <> rest))
                (fields <> [("ledger-answer", String answer)])
    _ -> failure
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

-- | How a refusal of the ledger is said, by the names of its failures. The provider is what refused, as in every report of a command.
refusedForFailures :: [Text] -> Text
refusedForFailures names = "refused by the provider for the ledger's failures " <> T.intercalate ", " names

{- | The ledger's failures named in its answer, each once, in the order the answer gives them: the failures of the Conway ledger, and,
for one that only wraps the failure of a rule below it, the failure it wraps.
-}
ledgerFailureNames :: Text -> [Text]
ledgerFailureNames = nub . failures
  where
    failures text = case T.breakOn "Conway" text of
        (_, rest)
            | T.null rest -> []
            | (name, after) <- T.span isAlphaNum rest ->
                [innermost name after | name `elem` conwayFailures] <> failures after
    innermost name after
        | "Failure" `T.isSuffixOf` name
        , Just below <- T.stripPrefix " (" after
        , (next, rest) <- T.span isAlphaNum below
        , Just (initial, _) <- T.uncons next
        , isUpper initial =
            innermost next rest
        | otherwise = name

-- | The failures of the Conway ledger rule, the constructors of its @ConwayLedgerPredFailure@.
conwayFailures :: [Text]
conwayFailures =
    [ "ConwayUtxowFailure"
    , "ConwayCertsFailure"
    , "ConwayGovFailure"
    , "ConwayWdrlNotDelegatedToDRep"
    , "ConwayTreasuryValueMismatch"
    , "ConwayTxRefScriptsSizeTooBig"
    , "ConwayMempoolFailure"
    , "ConwayWithdrawalsMissingAccounts"
    , "ConwayIncompleteWithdrawals"
    ]
