{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryValidityEndSpec
Description : Every transaction of @ckeri registry deploy@ carries public Singular's finite validity end

The command is run whole over a scripted write with the production window: public Singular's window from the
tip over its usual span, over a network time the test chooses, read through the provider's own tip. The one
thing the test moves is the tip: from one hand-over to the next. What is checked is what the command hands
over (the bodies of the signed transactions), how far it gets, and what it says where it stops.
-}
module Cardano.KERI.Deployment.RegistryValidityEndSpec (spec, readsSpec, devnet500, longNetwork, atTip, timeOf) where

import Cardano.KERI.Deployment.Registry.Chain (BodyWindow (..), TimeReached (..), ValidityEnd (..))
import Cardano.KERI.Deployment.Registry.Deploy (deployNeedMs)
import Cardano.KERI.Deployment.Registry.Provider (withRegistryProvider)
import Cardano.KERI.Deployment.Registry.ProviderRuntime (latestSessionOf)
import Cardano.KERI.Deployment.Registry.Window (bodyLifeIn, reachedIn, resolveTimeSource, validityEndIn, windowWithinIn)
import Cardano.KERI.Deployment.RegistryLedgerCommandSpec (
    Case (..),
    Hooks (..),
    Wired (..),
    idText,
    plainHooks,
    providerAt,
    wireWith,
    withDeploy,
 )
import Cardano.KERI.Deployment.RegistryTestSupport (addressOf)
import Cardano.KERI.Deployment.TestNetworkTime (TestNetwork (..), testNetworkTime, writeTimeSource)
import Cardano.Ledger.Allegra.Scripts (ValidityInterval (..))
import Cardano.Ledger.Api.Tx (bodyTxL)
import Cardano.Ledger.Api.Tx.Body (vldtTxBodyL)
import Cardano.Ledger.BaseTypes (StrictMaybe (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo (..))
import Control.Exception (SomeException, bracket, try)
import Control.Monad (forM_)
import Data.Aeson (encode, object, (.=))
import Data.ByteString.Lazy qualified as BSL
import Data.IORef (IORef, modifyIORef', newIORef, readIORef)
import Data.List (isInfixOf, isPrefixOf, nub, tails)
import Data.Text qualified as T
import Lens.Micro ((^.))
import Singular.CLI.Receipt (OutcomeClass (..), exitCodeOf)
import Singular.Registry.Evidence (NoWitness)
import Singular.Registry.LedgerProvider (ReadFailure (..), Session (..))
import Singular.Registry.NetworkTime (NetworkTime, NetworkTimeFailure (..), NetworkTimeManifest (..), slotStartMs)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import Singular.Registry.TimeSource (TimeSource (..))
import Singular.Testing.FakeService (Scene, Seen (..), respond, withFakeService)
import System.Directory (doesFileExist)
import System.Environment (lookupEnv, setEnv, unsetEnv)
import System.Exit (ExitCode (..))
import System.FilePath ((</>))
import System.IO.Temp (withSystemTempDirectory)
import Test.Hspec

-- ---------------------------------------------------------------------
-- The networks
-- ---------------------------------------------------------------------

-- | A network of the shape of preprod: a slot a second, a horizon far beyond an hour.
longNetwork :: TestNetwork
longNetwork = TestNetwork{slotSeconds = 1, epochLength = 432_000, securityParam = 2_160, activeSlotsCoeff = 0.05, zeroMs = 1_790_000_000_000, laterEra = Nothing}

{- | A network whose horizon is near: the ledger converts only to the end of the epoch that holds the slot
thirty after the tip, and an epoch is five hundred slots.
-}
shortNetwork :: TestNetwork
shortNetwork = longNetwork{epochLength = 500, securityParam = 10, activeSlotsCoeff = 1.0}

-- | A network whose slot is an hour long: an hour from the tip is the next slot, which is not usable.
hourSlotNetwork :: TestNetwork
hourSlotNetwork = longNetwork{slotSeconds = 3_600, zeroMs = 1_000_000_000_000}

{- | A network whose slot length changes inside the hour: slots of a second until the end of the second epoch, slot
two thousand, then slots of two seconds.
-}
changingNetwork :: TestNetwork
changingNetwork = longNetwork{epochLength = 1_000, laterEra = Just (2, 2)}

{- | The two chains of the demo, at their slots of a tenth of a second: a security parameter of ten and epochs of five
hundred slots, and the chain of the hosted jobs that sign outside the run, two hundred and ninety and nine hundred.
-}
devnet500, devnet900 :: TestNetwork
devnet500 = longNetwork{slotSeconds = 0.1, epochLength = 500, securityParam = 10, activeSlotsCoeff = 1.0}
devnet900 = devnet500{epochLength = 900, securityParam = 290}

-- | The block hash the service gives its tip.
tipHash :: T.Text
tipHash = T.replicate 32 "ab"

-- ---------------------------------------------------------------------
-- The service: the provider's tip
-- ---------------------------------------------------------------------

data Env = Env
    { envTime :: NetworkTime
    , envTip :: IORef Integer
    -- ^ the slot the provider's tip is at
    , envTipShape :: (Int, [(T.Text, T.Text)])
    -- ^ the status and the headers of the provider's answer to the tip
    , envTipStep :: Integer
    -- ^ how far the tip moves after each answer
    }

-- | The answers of the service: the tip where the test put it, and nothing for a question the window has no reason to ask.
service :: Env -> Scene
service env seen _ = do
    slot <- readIORef (envTip env)
    case seenPath seen of
        "/tip" -> do
            modifyIORef' (envTip env) (+ envTipStep env)
            case slotStartMs (envTime env) (SlotNo (fromInteger slot)) of
                Right start ->
                    uncurry
                        respond
                        (envTipShape env)
                        ( BSL.toStrict
                            ( encode
                                [ object
                                    [ "abs_slot" .= slot
                                    , "hash" .= tipHash
                                    , "block_height" .= (1 :: Int)
                                    , "block_no" .= (1 :: Int)
                                    , "epoch_no" .= (0 :: Int)
                                    , "epoch_slot" .= (0 :: Int)
                                    , "era" .= ("Conway" :: T.Text)
                                    , "block_time" .= (start `div` 1_000)
                                    ]
                                ]
                            )
                        )
                Left _ -> respond 500 [] ""
        _ -> respond 404 [] ""

-- ---------------------------------------------------------------------
-- A run
-- ---------------------------------------------------------------------

data Setup = Setup
    { setNetwork :: TestNetwork
    , setStartSlot :: Integer
    , setStep :: Integer
    , setTipMoves :: Integer
    {- ^ how far the tip moves each time it is asked for, as a chain's does while a command waits
    ^ the slots the tip moves by as each transaction is handed over
    -}
    , setTipShape :: (Int, [(T.Text, T.Text)])
    -- ^ the status and the headers of the provider's answer to the tip
    , setNoWindowFrom :: Maybe Int
    -- ^ the build from which the window is not usable, whatever the tip
    , setStaged :: Bool
    -- ^ whether the run builds every body before it sends one, as a run that signs from a vault does
    }

standard :: Setup
standard =
    Setup
        { setNetwork = longNetwork
        , setStartSlot = 100_000
        , setStep = 10
        , setTipMoves = 0
        , setTipShape = (200, [("content-type", "application/json"), ("content-range", "0-0/*")])
        , setNoWindowFrom = Nothing
        , setStaged = False
        }

-- | What a run left.
data Ran = Ran
    { ranCode :: ExitCode
    , ranOut :: String
    , ranHanded :: [ConwayTx]
    -- ^ what the write handed to the chain
    , ranAccepted :: [ConwayTx]
    -- ^ what the chain included
    , ranFiles :: [FilePath]
    -- ^ the deployment files that exist
    }

-- | The upper slot of a transaction's validity, if it has one.
upperOf :: ConwayTx -> Maybe Integer
upperOf tx = case invalidHereafter (tx ^. bodyTxL . vldtTxBodyL) of
    SJust (SlotNo upper) -> Just (toInteger upper)
    SNothing -> Nothing

-- | The count of the calls so far, then one more.
counted :: IORef Int -> IO Int
counted ref = modifyIORef' ref (+ 1) >> subtract 1 <$> readIORef ref

-- | The window of a build, unusable from the build the setup names.
limited :: Setup -> IORef Int -> IO ValidityEnd -> IO ValidityEnd
limited setup builds window = do
    n <- counted builds
    case setNoWindowFrom setup of
        Just from | n >= from -> pure NoUsableWindow
        _ -> window

filesOf :: Case -> IO [FilePath]
filesOf c = fmap concat . traverse (\path -> (\there -> [path | there]) <$> doesFileExist path) $ [caseDirectory c </> "release-identity.json", caseDirectory c </> "reference-outputs.json"]

run :: Setup -> IO Ran
run setup = withDeploy $ \c -> do
    time <- testNetworkTime (setNetwork setup)
    tip <- newIORef (setStartSlot setup)
    let env = Env{envTime = time, envTip = tip, envTipShape = setTipShape setup, envTipStep = setTipMoves setup}
    builds <- newIORef (0 :: Int)
    withSystemTempDirectory "network-time" $ \timeDirectory -> do
        writeTimeSource timeDirectory (setNetwork setup)
        withFakeService (service env) $ \base _ -> do
            let hooks =
                    plainHooks
                        { hookWindow = limited setup builds (windowOver (T.unpack base) timeDirectory)
                        , hookAfterHandoff = modifyIORef' tip (+ setStep setup)
                        , hookBodyLife = bodyLifeOver (T.unpack base) timeDirectory
                        , hookStaged = setStaged setup
                        }
            wired <- wireWith hooks (caseRuntime c) (casePayer c)
            (code, out, _) <- caseRun c (wiredScript wired) (providerAt base)
            handed <- wiredHanded wired
            accepted <- caseLanded c
            files <- filesOf c
            pure Ran{ranCode = code, ranOut = out, ranHanded = handed, ranAccepted = accepted, ranFiles = files}

-- | The tip each build saw: the start, and a step further for each transaction handed over before it.
tipOfBuild :: Setup -> Int -> Integer
tipOfBuild setup n = setStartSlot setup + setStep setup * toInteger n

-- | How many times a text holds another.
occurrences :: String -> String -> Int
occurrences needle haystack = length [() | rest <- tails haystack, needle `isPrefixOf` rest]

-- ---------------------------------------------------------------------
-- The cases
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "#546 registry deploy: every transaction carries public Singular's finite validity end" $ do
    endsSpec
    lifeSpec
    timeSourceSpec
    partialTipSpec

endsSpec :: Spec
endsSpec = do
    it "hands over all ten transactions, each valid until one hour after the tip of its own build, and creates the registry" $ do
        ran <- run standard
        ranOut ran `shouldSatisfy` (not . ("stopped" `isInfixOf`))
        ranCode ran `shouldBe` ExitSuccess
        length (ranHanded ran) `shouldBe` 10
        map upperOf (ranHanded ran) `shouldBe` [Just (tipOfBuild standard n + 3_600) | n <- [0 .. 9]]
        length (ranFiles ran) `shouldBe` 2
    it "reads the window again at each build: the ends differ as the tip moves, and no two transactions share one" $ do
        ran <- run standard{setStep = 25}
        ranCode ran `shouldBe` ExitSuccess
        let ends = map upperOf (ranHanded ran)
        length ends `shouldBe` 10
        length (distinct ends) `shouldBe` 10
    it "is cut by the ledger's horizon where the horizon is near: the last slot the ledger converts, below one hour" $ do
        ran <- run standard{setNetwork = shortNetwork, setStartSlot = 100}
        ranCode ran `shouldBe` ExitSuccess
        length (ranHanded ran) `shouldBe` 10
        map upperOf (ranHanded ran) `shouldBe` replicate 10 (Just 499)
    it "converts the instant an hour after the tip through the network's time: a slot that changes its length inside the hour is not extrapolated" $ do
        ran <- run standard{setNetwork = changingNetwork, setStartSlot = 1_500}
        ranCode ran `shouldBe` ExitSuccess
        -- the first era ends at slot 2,000, the instant 2,000 s; the instant an hour after the tip's start is 5,100 s,
        -- in the second era, whose slots last two seconds: slot 2,000 + (5,100 - 2,000) / 2
        map upperOf (ranHanded ran) `shouldBe` [Just (3_550 + 5 * toInteger n) | n <- [0 .. 9 :: Int]]
        map upperOf (ranHanded ran) `shouldNotBe` [Just (tipOfBuild standard{setStartSlot = 1_500} n + 3_600) | n <- [0 .. 9]]
    it "refuses the first publication by name, and hands over nothing, when no window from the tip is usable" $ do
        ran <- run standard{setNetwork = hourSlotNetwork, setStartSlot = 1_000}
        ranCode ran `shouldBe` exitCodeOf ClientRefusal
        ranOut ran `shouldSatisfy` ("no-usable-window" `isInfixOf`)
        ranOut ran `shouldSatisfy` ("stopped at: publish-booking-attestation" `isInfixOf`)
        length (ranHanded ran) `shouldBe` 0
        length (ranAccepted ran) `shouldBe` 0
    it "refuses a later step by name, before handing it over, and still reports what landed before it" $ do
        ran <- run standard{setNoWindowFrom = Just 2}
        ranCode ran `shouldBe` exitCodeOf ClientRefusal
        ranOut ran `shouldSatisfy` ("no-usable-window" `isInfixOf`)
        ranOut ran `shouldSatisfy` ("stopped at: publish-state-script" `isInfixOf`)
        length (ranHanded ran) `shouldBe` 2
        occurrences "\\nlanded: " (ranOut ran) `shouldBe` 2
        mapM_ (\tx -> ranOut ran `shouldSatisfy` (idText tx `isInfixOf`)) (ranHanded ran)
  where
    distinct = foldr (\x seen -> if x `elem` seen then seen else x : seen) []

{- | The network time a command is given: the directory the settings name (the option, else the variable, which the
command line reads), else preprod's pinned package. Below the command line the directory is the only thing given.
-}
timeSourceSpec :: Spec
timeSourceSpec = describe "the network time of a command" $ do
    it "is the directory given, as public Singular reads it, whatever the variable holds" $
        withSystemTempDirectory "network-time" $ \directory -> withSystemTempDirectory "other-time" $ \other -> do
            writeTimeSource directory changingNetwork
            writeTimeSource other hourSlotNetwork
            withTimeVariable (Just other) $ do
                resolved <- resolveTimeSource 42 (Just directory)
                case resolved of
                    Right (TimeSource manifest _ _) -> do
                        timeNetworkMagic manifest `shouldBe` 42
                        timeSystemStartMs manifest `shouldBe` zeroMs changingNetwork
                    Left failure -> expectationFailure ("the source named was not read: " <> show failure)
    it "is preprod's pinned package for preprod when no directory is given, whatever the variable holds" $
        withSystemTempDirectory "other-time" $ \other -> do
            writeTimeSource other hourSlotNetwork
            withTimeVariable (Just other) $ do
                resolved <- resolveTimeSource 1 Nothing
                case resolved of
                    Right (TimeSource manifest _ _) -> timeNetworkMagic manifest `shouldBe` 1
                    Left failure -> expectationFailure ("preprod's package was not read: " <> show failure)
    it "is refused for another network when no directory is given: no time is made up" $
        withTimeVariable Nothing $ do
            resolved <- resolveTimeSource 42 Nothing
            either Just (const Nothing) resolved `shouldBe` Just (NetworkTimeRefusal (UnknownTimeNetwork 42))

-- | An action with the variable set, or removed, and the variable as it was afterwards.
withTimeVariable :: Maybe FilePath -> IO a -> IO a
withTimeVariable wanted action =
    bracket
        (lookupEnv name <* maybe (unsetEnv name) (setEnv name) wanted)
        (maybe (unsetEnv name) (setEnv name))
        (const action)
  where
    name = "SINGULAR_NETWORK_TIME"

{- | The tip the window reads. A tip that is not given, because the service is unavailable or refuses the request, makes no
end. A tip that is one whole row is the tip, whatever partial marker the reply carries: the window is made of it.
-}
partialTipSpec :: Spec
partialTipSpec = describe "a tip the provider does not give, and a tip it gives with a partial marker" $ do
    forM_ ungivenTips $ \(name, shape) -> do
        it ("is refused by the window itself, and no end is made of it: " <> name) $ do
            outcome <- windowWith shape
            case outcome of
                Right end -> expectationFailure ("a window was made of a tip not given: " <> show end)
                Left failure -> show failure `shouldSatisfy` (not . null)
        it ("stops the deployment at its first publication by name, before anything is handed over: " <> name) $ do
            ran <- run standard{setTipShape = shape}
            ranCode ran `shouldBe` exitCodeOf NodeUnavailable
            ranOut ran `shouldSatisfy` ("stopped at: publish-booking-attestation" `isInfixOf`)
            length (ranHanded ran) `shouldBe` 0
            length (ranAccepted ran) `shouldBe` 0
    forM_ markedTips $ \(name, shape) -> do
        it ("is the tip, and the window is made of it, as of a whole reply: " <> name) $ do
            whole <- windowWith (200, [])
            marked <- windowWith shape
            whole `shouldSatisfy` either (const False) (const True)
            either (const "refused") show marked `shouldBe` either (const "refused") show whole
        it ("lets the deployment hand over its ten transactions, each valid until one hour after the tip of its own build: " <> name) $ do
            ran <- run standard{setTipShape = shape}
            ranCode ran `shouldBe` ExitSuccess
            length (ranHanded ran) `shouldBe` 10
            map upperOf (ranHanded ran) `shouldBe` [Just (tipOfBuild standard n + 3_600) | n <- [0 .. 9]]
    it "answers a tip that is given: the same run with the status 200 hands over its ten transactions" $ do
        ran <- run standard
        ranCode ran `shouldBe` ExitSuccess
        length (ranHanded ran) `shouldBe` 10
  where
    standardSlot = setStartSlot standard
    windowWith shape = do
        time <- testNetworkTime longNetwork
        tip <- newIORef standardSlot
        let env = Env{envTime = time, envTip = tip, envTipShape = shape, envTipStep = 0}
        withSystemTempDirectory "network-time" $ \timeDirectory -> do
            writeTimeSource timeDirectory longNetwork
            withFakeService (service env) $ \base _ -> try @SomeException (windowOver (T.unpack base) timeDirectory)
    ungivenTips =
        [ ("the service is unavailable (status 503)", (503, []))
        , ("the service refuses the request (status 400)", (400, []))
        ]
    markedTips =
        [ ("the status 206", (206, []))
        , ("a range that starts after the first row", (200, [("content-range", "5-5/10")]))
        ]

-- | The end of a transaction built now over the provider the settings name: the window of a session of its latest chain state.
windowOver :: String -> FilePath -> IO ValidityEnd
windowOver url timeDirectory = over url timeDirectory validityEndIn

-- | How long a transaction built now lives, over the same session.
bodyLifeOver :: String -> FilePath -> IO (Maybe Integer)
bodyLifeOver url timeDirectory = over url timeDirectory bodyLifeIn

-- | A read of a session of the latest chain state of the provider the settings name.
over :: String -> FilePath -> (Session NoWitness IO -> IO a) -> IO a
over url timeDirectory reading = do
    built <-
        withRegistryProvider
            ProviderSettings
                { providerUrl = addressOf url
                , providerMagic = 42
                , providerTokenFile = Nothing
                , providerTimeDirectory = Just timeDirectory
                }
            $ \ledger -> latestSessionOf ledger 42 reading
    case built of
        Left refusal -> fail (T.unpack refusal)
        Right (Left failure) -> fail (show failure)
        Right (Right answer) -> pure answer

{- | A run is refused before anything is built when a body built now would expire before the run has sent what it
builds. The life of a body is public Singular's window from the tip: it ends one slot before the ledger's horizon, on the
chain of five hundred slots one slot before the end of the tip's epoch. Where fewer than ten seconds are left, from slot
399 on, Singular waits for the horizon to move, which it does at slot 471, and gives a window into the next
epoch. So the run that loses money is the one that starts building with more than ten seconds left and is still
building, or sending, when they are gone: its first bodies end with this epoch and it cannot send them in time.
-}
lifeSpec :: Spec
lifeSpec = describe "a deploy whose transactions would expire before they are sent" $ do
    it "is refused before anything is built on the chain of 500 slots, saying how long a body lives, what the run needs and what to do" $ do
        ran <- at devnet500 True 340
        ranCode ran `shouldBe` exitCodeOf ClientRefusal
        ranOut ran `shouldSatisfy` ("window-too-short: a transaction built now can still reach the chain for 15 s" `isInfixOf`)
        ranOut ran `shouldSatisfy` ("this run of 10 transactions needs 25 s" `isInfixOf`)
        ranOut ran `shouldSatisfy` ("Wait 16 s and run it again" `isInfixOf`)
        ranOut ran `shouldSatisfy` ("start the chain with longer epochs" `isInfixOf`)
        length (ranHanded ran) `shouldBe` 0
        length (ranAccepted ran) `shouldBe` 0
        length (ranFiles ran) `shouldBe` 0
    forM_ [(249, "25 s of life", ExitSuccess, 10), (250, "24.9 s of life", exitCodeOf ClientRefusal, 0), (398, "the last tip that is answered with this epoch's end at once", exitCodeOf ClientRefusal, 0), (471, "the first tip whose bodies live into the next epoch", ExitSuccess, 10)] $ \(phase, what, code, handed) ->
        it ("is judged at slot " <> show phase <> " of an epoch of 500, " <> what) $ do
            ran <- at devnet500 True phase
            ranCode ran `shouldBe` code
            length (ranHanded ran) `shouldBe` handed
    forM_ [(250, 25, "the first refused slot"), (398, 11, "the last refused slot")] $ \(phase, seconds, what) ->
        it ("names the wait in whole seconds, rounded up, after which the same command passes, at " <> what) $ do
            refusedRun <- at devnet500 True phase
            ranOut refusedRun `shouldSatisfy` (("Wait " <> show seconds <> " s and run it again") `isInfixOf`)
            -- ten slots a second: the same command again, that long after
            again <- at devnet500 True (phase + 10 * seconds)
            ranCode again `shouldBe` ExitSuccess
            length (ranHanded again) `shouldBe` 10
    it "is not refused inside the last ten seconds of an epoch: the command waits for the next one, and every body ends together" $ do
        ran <- run standard{setNetwork = devnet500, setStartSlot = 100_400, setStep = 0, setStaged = True, setTipMoves = 5}
        ranCode ran `shouldBe` ExitSuccess
        length (ranHanded ran) `shouldBe` 10
        length (nub (map upperOf (ranHanded ran))) `shouldBe` 1
    it "is not refused at slot 398 when each body is sent as it is built: 10 s are enough for one, the control" $ do
        ran <- at devnet500 False 398
        ranCode ran `shouldBe` ExitSuccess
        length (ranHanded ran) `shouldBe` 10
    it "never refuses on the chain of 900 slots: at every slot of an epoch a body lives longer than a staged run needs" $ do
        lives <- livesAt devnet900 [99_900 + phase | phase <- [0 .. 899]]
        length lives `shouldBe` 900
        filter (maybe True (< deployNeedMs True 10)) lives `shouldBe` []
    it "never refuses on preprod's terms: a body lives the whole hour, at the end of an epoch too" $ do
        lives <- livesAt longNetwork [100_000, 302_399, 302_400, 431_999]
        lives `shouldBe` replicate 4 (Just 3_600_000)
    it "refuses every start measured to fail on the chain of 500 slots, before a transaction is built" $ do
        lives <- livesAt devnet500 [100_000 + readAt start | (start, False) <- measured500]
        length lives `shouldBe` 6
        map refused lives `shouldBe` replicate 6 True
    it "refuses three of the starts measured to succeed there, those read between 10 and 25 s before the epoch's end" $ do
        let succeeded = [start | (start, True) <- measured500, readAt start < 399 || readAt start > 470]
        lives <- livesAt devnet500 [100_000 + readAt start | start <- succeeded]
        zip succeeded (map refused lives) `shouldBe` [(5.5, False), (29.2, True), (31.9, True), (38.2, True), (46.3, False)]
    it "refuses the tip read by every measured run whose bodies ended with two different epochs, the runs that failed" $ do
        let split = [(tip, succeeded) | (tip, this, next, succeeded) <- measuredTips, this > 0, next > 0]
        map snd split `shouldBe` replicate 6 False
        length [() | (_, _, _, False) <- measuredTips] `shouldBe` 6
        lives <- livesAt devnet500 [100_000 + tip | (tip, _) <- split]
        map refused lives `shouldBe` replicate 6 True
    it "of the measured runs that succeeded, refuses only those that read their tip between 10 and 25 s before the epoch's end" $ do
        -- a tip from slot 399 to 470 is not judged here: there the command waits for the next epoch
        let succeeded = [tip | (tip, _, _, True) <- measuredTips, tip < 399 || tip > 470]
        length succeeded `shouldBe` 10
        lives <- livesAt devnet500 [100_000 + tip | tip <- succeeded]
        [tip | (tip, life) <- zip succeeded lives, refused life] `shouldBe` [305, 331]
    it "refuses none of the five starts measured on the chain of 900 slots, all of which succeeded" $ do
        lives <- livesAt devnet900 [99_900 + readAt start | start <- [2.4, 25.4, 45.2, 70.2, 88.3]]
        map refused lives `shouldBe` replicate 5 False
  where
    -- the slot of its epoch at which a command typed at this second of it reads the tip
    readAt :: Rational -> Integer
    readAt start = floor ((start + 1.5) * 10)
    refused = maybe True (< deployNeedMs True 10)
    at network staged phase = run standard{setNetwork = network, setStartSlot = 100_000 + phase, setStep = 0, setStaged = staged}

-- | How long a body built now lives, at each of these tips of the network.
livesAt :: TestNetwork -> [Integer] -> IO [Maybe Integer]
livesAt network slots = do
    time <- testNetworkTime network
    tip <- newIORef 0
    let env = Env{envTime = time, envTip = tip, envTipShape = setTipShape standard, envTipStep = 0}
    withSystemTempDirectory "network-time" $ \timeDirectory -> do
        writeTimeSource timeDirectory network
        withFakeService (service env) $ \base _ ->
            traverse (\slot -> modifyIORef' tip (const slot) >> bodyLifeOver (T.unpack base) timeDirectory) slots

{- | Every first start of a deploy with release 0.14.0 on the chain of 500 slots, 23 December 2026: the second of the
epoch at which the command was typed, and whether it succeeded. The receipts of those runs have the first read of the
tip about a second and a half after the command was typed.
-}
measured500 :: [(Rational, Bool)]
measured500 =
    [ (5.5, True)
    , (29.2, True)
    , (31.9, True)
    , (32.4, False)
    , (32.9, False)
    , (33.4, False)
    , (34.0, False)
    , (34.4, False)
    , (36.8, False)
    , (38.2, True)
    , (38.4, True)
    , (38.5, True)
    , (43.2, True)
    , (46.3, True)
    ]

{- | The same day's runs on the chain of 500 slots that left their built bodies: the slot of its epoch at which the run
first read the tip, how many of its ten bodies ended with that epoch and how many with the next, and whether it
succeeded.
-}
measuredTips :: [(Integer, Int, Int, Bool)]
measuredTips =
    [ (22, 10, 0, True)
    , (24, 10, 0, True)
    , (25, 10, 0, True)
    , (26, 10, 0, True)
    , (29, 10, 0, True)
    , (62, 10, 0, True)
    , (72, 10, 0, True)
    , (305, 10, 0, True)
    , (331, 10, 0, True)
    , (336, 9, 1, False)
    , (341, 8, 2, False)
    , (347, 7, 3, False)
    , (353, 6, 4, False)
    , (357, 5, 5, False)
    , (382, 1, 9, False)
    , (399, 0, 10, True)
    , (400, 0, 10, True)
    , (400, 0, 10, True)
    , (445, 0, 10, True)
    , (476, 0, 10, True)
    ]

-- ---------------------------------------------------------------------
-- The two reads of time a claim and a settlement make
-- ---------------------------------------------------------------------

-- | A read of a session of the latest chain state of a network whose tip is at this slot.
atTip :: TestNetwork -> Integer -> (Session NoWitness IO -> IO a) -> IO a
atTip network slot reading = do
    time <- testNetworkTime network
    tip <- newIORef slot
    let env = Env{envTime = time, envTip = tip, envTipShape = setTipShape standard, envTipStep = 0}
    withSystemTempDirectory "network-time" $ \timeDirectory -> do
        writeTimeSource timeDirectory network
        withFakeService (service env) $ \base _ -> over (T.unpack base) timeDirectory reading

-- | The time of a slot of the network, in POSIX milliseconds.
timeOf :: TestNetwork -> Integer -> IO Integer
timeOf network slot = do
    time <- testNetworkTime network
    either (fail . show) pure (slotStartMs time (SlotNo (fromInteger slot)))

readsSpec :: Spec
readsSpec = describe "#734 the two reads of time of a claim and of a settlement" $
    forM_ [("slots of a second", longNetwork, 1_000), ("slots of a tenth of a second", devnet500, 100)] $ \(name, network, slot) ->
        describe name $ do
            let tip = 100_000
                slots ms = ms `div` slot
                window width = atTip network tip (windowWithinIn width)
                reached time = atTip network tip (reachedIn time)
                built width = do
                    endMs <- timeOf network (tip + slots width)
                    pure (Just (BodyWindow (SlotNo (fromInteger tip)) (SlotNo (fromInteger (tip + slots width))) endMs))
            it "gives a window of the width asked, from the tip, with the time of its exclusive end" $ do
                expected <- built 40_000
                window 40_000 >>= (`shouldBe` expected)
                first <- timeOf network tip
                fmap (subtract first . windowEndMs) expected `shouldBe` Just 40_000
            it "gives no window wider than the width asked, one that is not a whole number of slots included" $ do
                expected <- built (slots 40_050 * slot)
                window 40_050 >>= (`shouldBe` expected)
            it "gives no window when the width asked leaves no usable slot" $
                window slot >>= (`shouldBe` Nothing)
            it "has reached the tip's own time, from the tip's slot" $ do
                now <- timeOf network tip
                reached now >>= (`shouldBe` ReachedFrom (SlotNo (fromInteger tip)))
            it "has not reached a millisecond past the tip's time, and says the tip's time" $ do
                now <- timeOf network tip
                reached (now + 1) >>= (`shouldBe` NotReached now)
            it "answers a time already passed with the first slot at or after it" $ do
                now <- timeOf network tip
                reached (now - 1) >>= (`shouldBe` ReachedFrom (SlotNo (fromInteger tip)))
                reached (now - slot - 1) >>= (`shouldBe` ReachedFrom (SlotNo (fromInteger (tip - 1))))
            it "answers a time seven days ahead, past the ledger's horizon, as not reached" $ do
                now <- timeOf network tip
                reached (now + 7 * 24 * 3_600_000) >>= (`shouldBe` NotReached now)
            -- the pinned history's last era is open, so no conversion of a later time fails: only the reads show the order
            it "asks for no slot of a time not reached: the network's time is read once, for the tip, and twice for a time reached" $ do
                now <- timeOf network tip
                let withReads time = atTip network tip $ \session -> do
                        asked <- newIORef (0 :: Int)
                        answer <- reachedIn time session{networkTime = modifyIORef' asked (+ 1) >> networkTime session}
                        (,) answer <$> readIORef asked
                withReads (now + 7 * 24 * 3_600_000) >>= (`shouldBe` (NotReached now, 1))
                withReads now >>= (`shouldBe` (ReachedFrom (SlotNo (fromInteger tip)), 2))
