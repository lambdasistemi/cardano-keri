{- |
Module      : Cardano.KERI.TestSupport.Overlay
Description : What the rule checker reads in an overlay file (#749)

A rule checker does not read the text of an overlay: it reads the graph @cq-rdf@ builds of it, in which each entity references its identifier. The
examples that judge an overlay read that graph, so an overlay whose labels reference one another's identifiers is not taken for a right one.
-}
module Cardano.KERI.TestSupport.Overlay (
    overlayIdentifiers,
    identifierIri,
) where

import Data.List (isInfixOf, stripPrefix)
import Data.Maybe (mapMaybe)
import System.Exit (ExitCode (..))
import System.Process (readProcessWithExitCode)

-- | The identifier @cq-rdf@ gives bytes of a kind.
identifierIri :: String -> String -> String
identifierIri kind bytes = "urn:cardano:id:" <> kind <> ":" <> bytes

{- | Each entity of an overlay file, as its label and the identifier it references in the graph @cq-rdf overlay@ builds of the file. Fails when @cq-rdf@
does not convert the file, or when an entity does not have exactly one label and one identifier.
-}
overlayIdentifiers :: FilePath -> IO [(String, String)]
overlayIdentifiers file = do
    (code, graph, complaint) <- readProcessWithExitCode "cq-rdf" ["overlay", "--in", file] ""
    case code of
        ExitSuccess -> mapM entity (filter (any ("a cardano:Entity" `isInfixOf`)) (blocks (lines graph)))
        ExitFailure n -> fail ("cq-rdf overlay ended " <> show n <> " on " <> file <> ": " <> complaint)
  where
    blocks ls = case break null (dropWhile null ls) of
        ([], _) -> []
        (block, rest) -> block : blocks rest
    entity block =
        case (mapMaybe (object "rdfs:label") block, mapMaybe (object "cardano:hasIdentifier") block) of
            ([['"' : quoted]], [['<' : iri]])
                | (label, "\"") <- break (== '"') quoted
                , (identifier, ">") <- break (== '>') iri ->
                    pure (label, identifier)
            _ -> fail ("an entity of " <> file <> " does not reference one identifier: " <> unlines block)
    -- the objects written after a predicate on one line, without the punctuation that ends the line
    object predicate line = stripPrefix predicate (dropWhile (== ' ') line) >>= pure . init . words
