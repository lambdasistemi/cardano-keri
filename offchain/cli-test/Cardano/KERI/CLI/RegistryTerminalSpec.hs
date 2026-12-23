{- |
Module      : Cardano.KERI.CLI.RegistryTerminalSpec
Description : What a command says on a terminal while it runs

The events a run traces are fed to the tracer a command is given, over a file in place of standard error,
once as a terminal and once not.
-}
module Cardano.KERI.CLI.RegistryTerminalSpec (spec) where

import Cardano.KERI.Deployment.Registry.Write (noticeBeforeSending, withCommandTracingOn)
import Control.Tracer (traceWith)
import Data.List (isInfixOf)
import Singular.CLI.Trace (
    Ended (..),
    Event (..),
    Fetch (..),
    How (..),
    SubmitVerdict (..),
    TipAt (..),
    Trace (..),
    TraceLevel (..),
    TraceRequest (..),
    TxEvent (..),
    What (..),
    noTraceRequest,
 )
import System.FilePath ((</>))
import System.IO (IOMode (WriteMode), withFile)
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

{- | What a run of one staged and one sent transaction traces: the reads, the build, the stage, the
submission the node answers as given, and the end of the command.
-}
run :: SubmitVerdict -> [Trace]
run verdict =
    map
        (Trace [])
        [ What (CommandStarted "registry register")
        , How (Fetched (Fetch ["journal", "transactions"] "haskell-lockness" 3.0 Done))
        , How (Tx (TxBuilt "register-1" 1.5 Done))
        , How (Staged "register-1" "fab95cdb")
        , How
            ( Tx
                TxSubmitted
                    { submitStep = "register-1"
                    , submitTxId = "78179739"
                    , submitLower = Nothing
                    , submitUpper = Just 530
                    , submitTip = TipSlot 500
                    , submitElapsed = 4.0
                    , submitVerdict = verdict
                    }
            )
        , What (CommandEnded "registry register" "success" 13_200)
        ]

-- | The lines the tracer of a command writes for these events.
said :: Bool -> TraceRequest -> [Trace] -> IO [String]
said terminal request events =
    withSystemTempDirectory "registry-terminal" $ \directory -> do
        let file = directory </> "stderr"
        withFile file WriteMode $ \handle ->
            withCommandTracingOn handle terminal request $ \tracer ->
                mapM_ (traceWith tracer) events
        contents <- readFile file
        length contents `seq` pure (lines contents)

spec :: Spec
spec = describe "what a registry command says on a terminal" $ do
    it "is one line for a transaction it sent, naming it, and nothing about its reads, its build, its stage or its end" $ do
        written <- said True noTraceRequest (run Accepted)
        written `shouldBe` ["transaction 78179739 sent; waiting until it is on the chain"]
    it "is nothing for a transaction the node did not accept: the summary gives the reason" $ do
        written <- said True noTraceRequest (run LedgerRefusedIt)
        written `shouldBe` []
    it "is the detail asked for with --trace how, every event a line" $ do
        written <- said True (TraceRequest (Just TraceHow) [] Nothing) (run Accepted)
        length written `shouldBe` 6
        written `shouldSatisfy` any ("fab95cdb" `isInfixOf`)
    it "is nothing off a terminal when no level is asked for" $ do
        written <- said False noTraceRequest (run Accepted)
        written `shouldBe` []
    it "says one line before a run that signs from a vault sends what it built: the vault route traces no transaction" $ do
        noticeBeforeSending True True 10 `shouldBe` Just "signing and sending 10 transactions; this can take a minute"
        noticeBeforeSending True True 1 `shouldBe` Just "signing and sending 1 transaction; this can take a minute"
    it "says nothing before a send off a terminal, for a run that signs elsewhere, or with nothing to send" $ do
        noticeBeforeSending False True 10 `shouldBe` Nothing
        noticeBeforeSending True False 10 `shouldBe` Nothing
        noticeBeforeSending True True 0 `shouldBe` Nothing
