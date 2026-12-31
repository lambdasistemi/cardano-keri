{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryUnreadSpec
Description : A read that cannot reach the provider says so in one line

@ckeri status@, @ckeri checkpoint@ and @ckeri attestation read@ only read the chain. When the provider cannot be read they end with
status 12, print nothing on standard output, and say one line on standard error that names what was not read and the host of the
provider, and nothing else of its address. What the chain answers, "no checkpoint" among them, is an answer and keeps its text.

The three ways a provider cannot be read are made on this machine, with no network: a port nothing listens on, a port that accepts a
connection and never answers, and a port that answers with a body that is not the service's. A drop part of the way is made by a
session that answers its first reads and refuses a later one.
-}
module Cardano.KERI.Deployment.RegistryUnreadSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.CLI (parseInstructionsFor, runInstructions, runReadLine)
import Cardano.KERI.Deployment.Registry.Command.Common (loadPrimaryBlueprint, productionResolver)
import Cardano.KERI.Deployment.Registry.Command.Read (ProviderReadOpener, resolvingUnread, sayingUnread)
import Cardano.KERI.Deployment.Registry.SessionReads (spelledOutput)
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec (runWith, stub, withFiles)
import Cardano.KERI.Deployment.RegistryReadbackSpec (World (..), honest, providerOf, worldOf)
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf, librarySaid, namesNothingOfTheProgram, quoted, receiptField, testKeyFile, unreadableProvider, withheldSentence)
import Cardano.KERI.TestSupport.Capture (capturing)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Control.Concurrent.Async (withAsync)
import Control.Exception (bracket, try)
import Control.Monad (forM_, forever, unless, void, (>=>))
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.Either (fromLeft)
import Data.IORef (modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf)
import Data.Maybe (fromJust)
import Data.Text qualified as T
import Data.Version (makeVersion)
import Network.Socket (
    Family (AF_INET),
    PortNumber,
    ShutdownCmd (ShutdownSend),
    SockAddr (SockAddrInet),
    Socket,
    SocketType (Stream),
    accept,
    bind,
    close,
    defaultProtocol,
    listen,
    shutdown,
    socket,
    socketPort,
    tupleToHostAddress,
 )
import Network.Socket.ByteString (recv, sendAll)
import Paths_cardano_keri (getDataFileName)
import Singular.Registry.Evidence (SessionId (..))
import Singular.Registry.LedgerProvider (
    AcquireFailure (..),
    HistoryFailure (..),
    LedgerProvider (..),
    ReadFailure (..),
    Session (..),
    TransactionLookup (..),
    WithheldText (..),
 )
import Singular.Registry.NetworkTime (NetworkTimeFailure (..))
import Singular.Registry.ProviderAddress (shownAddress)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.StateToken (parseStateToken)
import System.Environment (getEnv)
import System.Exit (ExitCode (..))
import System.IO (stderr, stdout)
import Test.Hspec (Spec, describe, it, shouldBe, shouldSatisfy)

spec :: Spec
spec = describe "a read that cannot reach the provider" $ do
    describe "ends with status 12, prints nothing, and says one line that names the provider's host and nothing else of its address" $ do
        forM_ readers $ \(command, what) -> do
            it (unwords command <> " when the connection is refused") $
                refusing $
                    \port -> unreadAt port command what
            it (unwords command <> " when the answer cannot be read") $
                answeringRubbish $
                    \port -> unreadAt port command what
        it "checkpoint when no answer comes in time" $
            silent $
                \port -> unreadAt port ["checkpoint"] "the checkpoint"

    describe "a line with the library's capability switches runs as the line without them, a keyed provider address included" $
        forM_ ["status", "checkpoint"] $ \command ->
            forM_ [("a plain address", "", ""), ("a keyed address", "SECRET-USER:SECRET-PW@", "?probe=SECRET-QUERY#SECRET-FRAGMENT")] $ \(form, user, secrets) ->
                forM_ [[], ["--settings-capabilities-disable-x"], ["--settings-capabilities-enable-x"]] $ \switch ->
                    it (unwords (command : switch) <> ", " <> form <> ": one request, and nothing of the address") $
                        counting $ \port asked -> do
                            blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
                            let url = "http://" <> user <> "127.0.0.1:" <> show port <> "/api/v1" <> secrets
                                args = [command, "--aid", aid, "--koios-url", url, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint]
                            ran <- captured (runReadLine (makeVersion [0]) "description" (args <> switch))
                            ran `shouldBe` (ExitFailure 12, "", line "the checkpoint" "127.0.0.1")
                            asked >>= (`shouldBe` 1)

    describe "not registered is an answer, and a provider that cannot be read is not" $ do
        it "says that no output holds the identifier's token, and decides nothing from that alone, when the provider shows no history" $ do
            w <- worldOf "reference:I01"
            (outcome, out, err) <- readOver w (stub (providerOf [] (const (Right [])))) "checkpoint"
            (outcome, err) `shouldBe` (ExitFailure 17, "nothing was submitted; nothing was spent\n")
            lines out `shouldSatisfy` any ("checkpoint: none" `isPrefixOf`)
            lines out `shouldSatisfy` elem "status: read-unavailable"
        it "says nothing about the identifier when the read of its token is not answered" $ do
            w <- worldOf "reference:I01"
            forM_ ["checkpoint", "status"] $
                readOver w (stub (honest w){outputs = \_ -> pure (Left unavailable)}) >=> unreadFrom "the checkpoint"
        it "says the same when the session cannot be acquired" $ do
            w <- worldOf "reference:I01"
            let opener :: ProviderReadOpener
                opener _ use = use (unreadableProvider (AcquisitionReadFailure unavailable))
            readOver w opener "checkpoint" >>= unreadFrom "the checkpoint"

    describe "a drop part of the way, some reads already answered, ends the command the same way: no part of the state is printed" $ do
        forM_ (drops unavailable) $ \(name, dropped) ->
            it name $ do
                w <- worldOf "reference:I01"
                forM_ ["checkpoint", "status"] $
                    readOver w (stub (dropped (honest w))) >=> unreadFrom "the checkpoint"
        forM_ (drops (ReleasedSession (SessionId "released"))) $ \(name, dropped) ->
            it (name <> ", the provider no longer holding the point") $ do
                w <- worldOf "reference:I01"
                readOver w (stub (dropped (honest w))) "checkpoint" >>= unreadFrom "the checkpoint"

    it "ends the same way when the point is lost while the registry is derived, which the derivation does not count as an outage" $ do
        blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadPrimaryBlueprint >>= either fail pure
        token <- either (fail . T.unpack) pure (parseStateToken (T.pack stateToken))
        let released = (providerOf [] (const (Right []))){outputs = \_ -> pure (Left (ReleasedSession (SessionId "released")))}
            ledger = LedgerProvider{acquire = \_ use -> Right <$> use released, submitTx = \_ _ -> fail "a transaction was submitted"}
            settings = ProviderSettings{providerUrl = addressOf "http://provider.invalid/api/v1", providerMagic = 1, providerTokenFile = Nothing, providerTimeDirectory = Nothing}
        ran <- captured (sayingUnread "the checkpoint" (shownAddress (providerUrl settings)) (void (resolvingUnread productionResolver settings ledger blueprint token)))
        unreadFrom "the checkpoint" ran

    describe "registry advance, where the provider library keeps the reason to itself" $
        forM_ [("a provider that refuses the key with 403", answeringForbidden), ("a provider that answers nothing", refusing)] $ \(name, at) ->
            it ("says it did not answer, failed or refused, and not which: " <> name) $ at advanceAt

    describe "what the provider answers keeps its words" $ do
        it "keeps a read the provider refuses, inside the links, as the reason of the link" $ do
            w <- worldOf "reference:I01"
            let refused = BackendReadFailure "operation not covered"
            (outcome, out, err) <- readOver w (stub (honest w){transactions = \_ -> pure (Left (HistoryReadFailure refused))}) "checkpoint"
            (outcome, err) `shouldBe` (ExitSuccess, "")
            lines out `shouldSatisfy` ("links: not linked" `elem`)
            out `shouldSatisfy` ("operation not covered" `isInfixOf`)
        it "says that reason in words, without the names of the program" $ do
            w <- worldOf "reference:I01"
            let refused = BackendReadFailure "operation not covered"
            (_, out, _) <- readOver w (stub (honest w){transactions = \_ -> pure (Left (HistoryReadFailure refused))}) "checkpoint"
            lines out `shouldSatisfy` (("reason: the read of the booking-transaction failed: the history could not be read; " <> quoted "operation not covered") `elem`)
            namesNothingOfTheProgram (lines out)
        -- what Singular's provider makes of an answer whose body is not the one asked: the name of its refusal and no words
        let wrongBody = BackendReadFailure "EntryNotAsked OperationTransactions 0"
        forM_ ["checkpoint", "status"] $ \command -> do
            it (command <> " quotes what the reader said of the booking transaction, and names nothing of the program itself") $ do
                w <- worldOf "reference:I01"
                (outcome, out, err) <- readOver w (stub (honest w){transactions = \_ -> pure (Left (HistoryReadFailure wrongBody))}) command
                (outcome, err) `shouldBe` (ExitSuccess, "")
                lines out `shouldSatisfy` ("links: not linked" `elem`)
                lines out `shouldSatisfy` (("reason: the read of the booking-transaction failed: the history could not be read; " <> quoted "EntryNotAsked OperationTransactions 0") `elem`)
                namesNothingOfTheProgram (lines out)
            it (command <> " quotes what the reader said of the fold's place, and names nothing of the program itself") $ do
                w <- worldOf "reference:I01"
                (outcome, out, err) <- readOver w (stub (honest w){inclusion = \_ -> pure (Left wrongBody)}) command
                (outcome, err) `shouldBe` (ExitSuccess, "")
                lines out `shouldSatisfy` ("links: complete" `elem`)
                lines out `shouldSatisfy` (("fold-chain-point: not linked (the read of the fold's place failed; " <> librarySaid "EntryNotAsked OperationTransactions 0" <> ")") `elem`)
                namesNothingOfTheProgram (lines out)
        it "says in words why the provider did not place the fold, when the reason is not one of its own words" $ do
            w <- worldOf "reference:I01"
            let ref = fst (wHolding w)
            (outcome, out, _) <- readOver w (stub (honest w){inclusion = \_ -> pure (Left (MissingOutput ref))}) "checkpoint"
            outcome `shouldBe` ExitSuccess
            lines out `shouldSatisfy` (("fold-chain-point: not linked (the provider refused the read of the fold's place: the provider shows no output " <> spelledOutput ref <> ")") `elem`)
        it "names a transaction the archive does not hold by its id alone" $ do
            w <- worldOf "reference:I01"
            (outcome, out, _) <- readOver w (stub (honest w){transactions = pure . Right . fmap NotHeldByArchive}) "checkpoint"
            outcome `shouldBe` ExitSuccess
            lines out `shouldSatisfy` any ("reason: the provider refused the read of the booking-transaction: the archive of the provider does not hold the transaction " `isPrefixOf`)
            namesNothingOfTheProgram (lines out)
        let untimely = NetworkTimeRefusal MissingTimeHorizon
            untimelyWords = "the network time was refused: the time data cannot be used: it gives no end of what it covers\nnothing was submitted; nothing was spent\n"
            saysInWords said (outcome, out, err) = do
                (outcome, out) `shouldBe` (ExitFailure 1, "")
                err `shouldSatisfy` (said `isPrefixOf`)
                namesNothingOfTheProgram (lines err)
        it "says in words why a session could not be acquired for a cause that is no outage" $ do
            w <- worldOf "reference:I01"
            let opener :: ProviderReadOpener
                opener _ use = use (unreadableProvider (AcquisitionReadFailure untimely))
            readOver w opener "checkpoint" >>= saysInWords ("ckeri: provider-not-acquired: " <> untimelyWords)
        forM_
            [ ("the session cannot be acquired", Left (AcquisitionReadFailure untimely), "ckeri: provider-not-acquired: " <> untimelyWords)
            , ("a read of outputs is refused", Right (ConflictingOutput (TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 0x2a))))) (TxIx 0))), "ckeri: provider-read-failed: the provider shows conflicting outputs for ")
            ]
            $ \(what, refusal, said) ->
                it ("says in words why the registry could not be derived when " <> what) $ do
                    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadPrimaryBlueprint >>= either fail pure
                    token <- either (fail . T.unpack) pure (parseStateToken (T.pack stateToken))
                    let ledger =
                            LedgerProvider
                                { acquire = \_ use -> case refusal of
                                    Left failure -> pure (Left failure)
                                    Right failure -> Right <$> use (providerOf [] (const (Right []))){outputs = \_ -> pure (Left failure)}
                                , submitTx = \_ _ -> fail "a transaction was submitted"
                                }
                        settings = ProviderSettings{providerUrl = addressOf "http://provider.invalid/api/v1", providerMagic = 1, providerTokenFile = Nothing, providerTimeDirectory = Nothing}
                    ran <- captured (sayingUnread "the checkpoint" (shownAddress (providerUrl settings)) (void (resolvingUnread productionResolver settings ledger blueprint token)))
                    saysInWords said ran
        it "keeps what the chain shows when two outputs hold the identifier's token" $ do
            w <- worldOf "reference:I01"
            (outcome, out, err) <- readOver w (stub (providerOf [wHolding w, wHolding w] (const (Right [])))) "checkpoint"
            (outcome, err) `shouldBe` (ExitFailure 18, "nothing was submitted; nothing was spent\n")
            lines out `shouldSatisfy` elem "status: read-unavailable"
            lines out `shouldSatisfy` elem "reason: more than one output holds the active token"
  where
    readers = [(["status"], "the checkpoint"), (["checkpoint"], "the checkpoint"), (["attestation", "read"], "the attestations")]
    unavailable = ProviderUnavailable (WithheldText "s3cretanswer")
    drops :: ReadFailure -> [(String, Session w IO -> Session w IO)]
    drops failure =
        [ ("at the walk of the token's path", \s -> s{tokenPath = \_ _ -> pure (Left (HistoryReadFailure failure))})
        , ("at the read of the booking", \s -> s{transactions = \_ -> pure (Left (HistoryReadFailure failure))})
        , ("at the read of the fold's place", \s -> s{inclusion = \_ -> pure (Left failure)})
        ]

-- | The identifier every read here asks for.
aid :: String
aid = "DKx2eNz1Wnq8AkCuLVA5IaAWze0OncYRfoF3LQG5H-PZ"

-- | The one line of a read that could not be done, at this host.
line :: String -> String -> String
line what host = "ckeri: " <> what <> " could not be read from the provider at " <> host <> "; this command sent nothing and can be run again\n"

-- | A command over the registry of a world, with its provider's session given: the address in its arguments is @http://provider.invalid/api/v1@.
readOver :: World -> ProviderReadOpener -> String -> IO (ExitCode, String, String)
readOver w opener command =
    withFiles w $ \(resolver, arguments) ->
        runWith opener resolver ([command, "--aid", aid] <> arguments)

-- | The command ended as one that could not read its provider.
unreadFrom :: String -> (ExitCode, String, String) -> IO ()
unreadFrom what ran = ran `shouldBe` (ExitFailure 12, "", line what "provider.invalid")

{- | The command as the program runs it, over the real provider at a port of this machine, its address carrying a user, a password, a
path and a token: the line it says holds the host and none of them.
-}
unreadAt :: PortNumber -> [String] -> String -> IO ()
unreadAt port command what = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    let url = "http://alice:s3cretpass@127.0.0.1:" <> show port <> "/p4thsegment?token=t0kenvalue"
        args = command <> ["--aid", aid, "--koios-url", url, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint]
    instructions <- parseInstructionsFor args >>= either (fail . show) pure
    ran <- captured (runInstructions instructions)
    ran `shouldBe` (ExitFailure 12, "", line what "127.0.0.1")

{- | The advance as the program runs it, over the real provider at a port of this machine: it stops as one whose provider could not be read,
says what that may be, and holds nothing of the address or of what was answered.
-}
advanceAt :: PortNumber -> IO ()
advanceAt port = do
    blueprint <- getEnv "KERI_ATTESTED_BLUEPRINT"
    rotation <- getDataFileName "deployment-test/fixtures/kli-export-2-of-5-rotation.cesr"
    let url = "http://alice:s3cretpass@127.0.0.1:" <> show port <> "/p4thsegment?token=t0kenvalue"
        args = ["registry", "advance", "--aid", aid, "--rotation-export", rotation, "--signing-key", testKeyFile, "--koios-url", url, "--network-magic", "1", "--state-token", stateToken, "--blueprint", blueprint]
    instructions <- parseInstructionsFor args >>= either (fail . show) pure
    (code, out, err) <- captured (runInstructions instructions)
    code `shouldBe` ExitFailure 12
    receiptField "reason" out `shouldBe` Just ("the provider could not be read: " <> withheldSentence)
    filter (`isInfixOf` (out <> err)) ["alice", "s3cretpass", "p4thsegment", "t0kenvalue", "s3cretbody"] `shouldBe` []

-- | A state token no registry has: a 28-byte policy and a 32-byte name, in hex.
stateToken :: String
stateToken = replicate 56 'a' <> "." <> replicate 64 'b'

-- | What an action ends with: its exit status, what it printed and what it printed as an error.
captured :: IO () -> IO (ExitCode, String, String)
captured action = do
    ((outcome, out), err) <-
        capturing stderr . capturing stdout $
            fromLeft ExitSuccess <$> (try action :: IO (Either ExitCode ()))
    pure (outcome, out, err)

-- | A socket listening on a port of this machine, chosen by the system.
listening :: (Socket -> PortNumber -> IO a) -> IO a
listening use =
    bracket (socket AF_INET Stream defaultProtocol) close $ \server -> do
        bind server (SockAddrInet 0 (tupleToHostAddress (127, 0, 0, 1)))
        listen server 16
        socketPort server >>= use server

-- | A port nothing listens on: taken, then given back.
refusing :: (PortNumber -> IO a) -> IO a
refusing use = listening (\_ port -> pure port) >>= use

-- | A port that takes a connection and never answers: the system completes the connection, and nobody accepts it.
silent :: (PortNumber -> IO a) -> IO a
silent use = listening (const use)

-- | A port that answers every request with success and a body that is not the service's.
answeringRubbish :: (PortNumber -> IO a) -> IO a
answeringRubbish = answeringAfter (pure ())

-- | A port that refuses every request as one whose key it does not accept.
answeringForbidden :: (PortNumber -> IO a) -> IO a
answeringForbidden = answeringWith "HTTP/1.1 403 Forbidden\r\nContent-Type: text/plain\r\nContent-Length: 10\r\nConnection: close\r\n\r\ns3cretbody" (pure ())

-- | 'answeringRubbish', with the number of requests answered so far.
counting :: (PortNumber -> IO Int -> IO a) -> IO a
counting use = do
    asked <- newIORef (0 :: Int)
    answeringAfter (modifyIORef' asked succ) $ \port -> use port (readIORef asked)

-- | A port that answers as 'answeringRubbish' does, running an action on each request it reads.
answeringAfter :: IO () -> (PortNumber -> IO a) -> IO a
answeringAfter = answeringWith "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 7\r\nConnection: close\r\n\r\nrubbish"

-- | A port that gives every request it reads the same answer, running an action on each.
answeringWith :: String -> IO () -> (PortNumber -> IO a) -> IO a
answeringWith response heard use = listening $ \server port ->
    withAsync (forever (answer server)) $ \_ -> use port
  where
    answer server =
        bracket (fst <$> accept server) close $ \client -> do
            _ <- recv client 65536
            heard
            sendAll client (B8.pack response)
            shutdown client ShutdownSend
            drain client
    drain client = do
        chunk <- recv client 65536
        unless (BS.null chunk) (drain client)
