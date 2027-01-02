{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryDeploySpec
Description : a registry is deployed in order, from one seed, and reports what landed

A deployment runs against a chain that keeps its unspent outputs and refuses a
transaction that spends what is not there, spends what is already spent, or does
not balance: the lovelace its inputs hold are what its outputs, its fee, its
donation and the deposits it pays take. On it the deployment is observed from
outside: the transactions it submits, the outputs they leave, what it reports
and what it writes. Every expected value is spelled out here or derived again
from the facts the deployment names, never read back from the code that made it.
-}
module Cardano.KERI.Deployment.RegistryDeploySpec (
    spec,

    -- * The chain, for the specs of the command
    Chain (..),
    Faults (..),
    noFaults,
    walletAddress,
    walletOutputs,
    expectedSeedIn,
    lifecycleAccount,
    registrationsOf,
    testTerms,
    newChain,
    chainRuntime,
    chainRuntimeUnder,
    freeOutputs,
    deployOn,
    loadTestBlueprint,
    pricedParameters,
    chargedParameters,

    -- * The units a transaction declares, as the node sees them
    declaredBy,
    atMeasuredWithMargin,
    needsOneMore,
    needsOneMoreThanDeclared,
    memoryStatedAfter,
    missingOverAndExtra,
    extraPurpose,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (
    ApplicationParameters (..),
    OutputReference (..),
    RegistryIdentity (..),
    locatorDatumData,
 )
import Cardano.KERI.AID.Consumer (Release (..))
import Cardano.KERI.AID.Release (ReleaseIdentity (..), releaseClaimTerms)
import Cardano.KERI.Deployment.AdvanceAttestationScripts (AdvanceAttestation (..))
import Cardano.KERI.Deployment.BlueprintAlteration (alteredBlueprint, checkpointSpend, danglingReference)
import Cardano.KERI.Deployment.LedgerContext (repaymentDatum)
import Cardano.KERI.Deployment.RefusalAt (purposeName)
import Cardano.KERI.Deployment.Registry (
    AttestedRegistry (..),
    RegistryScripts (..),
    RegistryTerms (..),
    deriveAttestedRegistryScripts,
 )
import Cardano.KERI.Deployment.Registry.Chain (Loaded (..), Refusal (..), RegistryRuntime (..), TimeReached (..), ValidityEnd (..), deriveDeployment, loadDeployment)
import Cardano.KERI.Deployment.Registry.Command.Common (renderTxIn)
import Cardano.KERI.Deployment.Registry.Command.Deploy (renderFailure)
import Cardano.KERI.Deployment.Registry.Deploy
import Cardano.KERI.Deployment.Registry.Files (ReferenceRecord (..), ScriptReference (..))
import Cardano.KERI.Deployment.Registry.SessionReads (providerOutage)
import Cardano.KERI.Deployment.Registry.Transaction.Deploy (publishReferenceScript)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), configurationTokenName, locatorTokenName, outputReferenceOf, scriptOfProgram)
import Cardano.KERI.Deployment.RegistryTestSupport (registryScriptsOf, seedName, settleByScript)
import Cardano.KERI.Deployment.Script (Blueprint (..), CheckpointTerms (..), Observers (..), RefutationRule (..), ScriptArtifact (..), loadBlueprint)
import Cardano.KERI.Deployment.SingularFunding (singularFundingRules)
import Cardano.KERI.Deployment.TransactionRuntime (
    TransactionRuntime (..),
    renderTransactionId,
    signWithPaymentKey,
    transactionId,
 )
import Cardano.KERI.Deployment.TransactionRuntime.Fixtures (testPParams)
import Cardano.Ledger.Address (AccountAddress (..), AccountId (..), Addr (..))
import Cardano.Ledger.Alonzo.PParams (ppPricesL)
import Cardano.Ledger.Alonzo.Plutus.Evaluate (TransactionScriptFailure (UnknownTxIn))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..), Prices (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.PParams (ppCoinsPerUTxOByteL)
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), binaryDataToData)
import Cardano.Ledger.Api.Tx (bodyTxL, estimateMinFeeTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    certsTxBodyL,
    collateralInputsTxBodyL,
    feeTxBodyL,
    inputsTxBodyL,
    outputsTxBodyL,
    treasuryDonationTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (
    TxOut,
    addrTxOutL,
    coinTxOutL,
    datumTxOutL,
    getMinCoinTxOut,
    mkBasicTxOut,
    referenceScriptTxOutL,
    valueTxOutL,
 )
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (
    Inject (..),
    Network (..),
    StrictMaybe (SJust, SNothing),
    TxIx (..),
    boundRational,
 )
import Cardano.Ledger.Coin (Coin (..), CoinPerByte (..), compactCoinOrError)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.PParams (ppMinFeeRefScriptCostPerByteL)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Conway.TxCert (
    ConwayDelegCert (ConwayRegCert),
    ConwayTxCert (ConwayTxCertDeleg),
 )
import Cardano.Ledger.Core (PParams, Script, ppMaxTxSizeL, sizeTxF)
import Cardano.Ledger.Credential (Credential (KeyHashObj, ScriptHashObj), StakeReference (StakeRefBase, StakeRefNull))
import Cardano.Ledger.Hashes (KeyHash (..), ScriptHash (..), extractHash, unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..), unTxId)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (EvaluateTxResult)
import Cardano.Node.Client.Submitter (SubmitResult (..))
import Control.Exception (SomeException, throwIO, try)
import Control.Monad (forM, forM_, void, when)
import Data.Aeson (Value, object, (.=))
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Short qualified as SBS
import Data.Either (fromLeft, isRight)
import Data.Foldable (toList)
import Data.IORef (IORef, atomicModifyIORef', modifyIORef', newIORef, readIORef)
import Data.List (intercalate, isInfixOf)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromJust, fromMaybe, isJust, listToMaybe)
import Data.Ratio ((%))
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text qualified as T
import Data.Word (Word8)
import Lens.Micro ((&), (.~), (^.))
import Numeric.Natural (Natural)
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum, scriptHashBytes)
import System.Environment (getEnv, lookupEnv)
import Test.Hspec (Spec, beforeAll, describe, it, shouldBe, shouldContain, shouldSatisfy)

-- ---------------------------------------------------------------------
-- A chain that keeps its outputs
-- ---------------------------------------------------------------------

data Chain = Chain
    { chainOutputs :: !(Map TxIn (TxOut ConwayEra))
    , chainAccepted :: ![ConwayTx]
    -- ^ the transactions accepted, newest first
    , chainSubmissions :: !Int
    -- ^ every submission attempted, accepted or not
    , chainEvaluations :: !Int
    , chainObservations :: !Int
    , chainCalls :: !Int
    -- ^ every call the runtime answered
    , chainReported :: ![Landed]
    -- ^ what the deployment reported as it settled, newest first
    , chainReportedAtSubmission :: ![Int]
    -- ^ how many transactions had been reported when each submission arrived, newest first
    , chainRegistered :: !(Set AccountAddress)
    -- ^ the reward accounts the chain holds registered
    , chainParameters :: !(PParams ConwayEra)
    -- ^ the protocol parameters it answers with
    }

-- | What goes wrong, and when. Counts start at zero.
data Faults = Faults
    { rejectSubmissionAt :: !(Maybe Int)
    -- ^ the submission with this number is refused by the node
    , failObservationAt :: !(Maybe Int)
    -- ^ the observation with this number never sees the transaction settle
    , afterAccepted :: Int -> Chain -> Chain
    -- ^ what the world does after the n-th accepted transaction
    , distortEvaluation ::
        Int ->
        EvaluateTxResult ConwayEra ->
        EvaluateTxResult ConwayEra
    -- ^ what the node answers to the n-th evaluation, from what it would answer
    , distortEvaluationOf :: ConwayTx -> EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
    -- ^ what the node answers to the transaction it evaluates, from what it would answer: the units the transaction declares are in its redeemers
    , distortForeseen :: ConwayTx -> EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
    -- ^ what the evaluation made before anything is sent answers for a transaction, from what it would answer
    }

noFaults :: Faults
noFaults =
    Faults
        { rejectSubmissionAt = Nothing
        , failObservationAt = Nothing
        , afterAccepted = const id
        , distortEvaluation = const id
        , distortEvaluationOf = const id
        , distortForeseen = const id
        }

walletAddress :: Addr
walletAddress =
    Addr
        Testnet
        (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x11)))))
        StakeRefNull

txInOf :: Word8 -> Integer -> TxIn
txInOf n index =
    TxIn
        (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes (BS.replicate 32 n)))))
        (TxIx (fromInteger index))

ada :: Integer -> Coin
ada = Coin . (* 1_000_000)

{- | The wallet before the deployment: a dust output, an output that holds a
token, the output the registry will be created from (the least of those that
hold lovelace alone and at least ten ada), and the outputs that pay for the
rest.
-}
walletOutputs :: [(TxIn, TxOut ConwayEra)]
walletOutputs =
    [ (txInOf 0xa1 0, mkBasicTxOut walletAddress (inject (ada 3)))
    , (txInOf 0xa2 0, mkBasicTxOut walletAddress (MaryValue (ada 15) tokenAsset))
    , (expectedSeedIn, mkBasicTxOut walletAddress (inject (ada 22)))
    , (txInOf 0xa4 0, mkBasicTxOut walletAddress (inject (ada 30)))
    , (txInOf 0xa5 2, mkBasicTxOut walletAddress (inject (ada 5_000)))
    , (txInOf 0xa6 1, mkBasicTxOut walletAddress (inject (ada 4_000)))
    ]
  where
    tokenAsset =
        MultiAsset
            ( Map.singleton
                (PolicyID (scriptHashOf 0x77))
                (Map.singleton (AssetName (SBS.toShort "token")) 1)
            )

-- | The output the registry of these tests is created from.
expectedSeedIn :: TxIn
expectedSeedIn = txInOf 0xa3 4

scriptHashOf :: Word8 -> ScriptHash
scriptHashOf n = ScriptHash (fromJust (hashFromBytes (BS.replicate 28 n)))

newChain :: [(TxIn, TxOut ConwayEra)] -> Chain
newChain outputs = Chain (Map.fromList outputs) [] 0 0 0 0 [] [] Set.empty pricedParameters

{- | Protocol parameters whose prices are not zero, so a fee follows the units a
transaction declares.
-}
pricedParameters :: PParams ConwayEra
pricedParameters =
    testPParams
        & ppMaxTxSizeL .~ 16_384
        & ppPricesL
            .~ Prices
                { prMem = fromJust (boundRational (577 % 10_000))
                , prSteps = fromJust (boundRational (721 % 10_000_000))
                }

-- | Deploy over the chain of 'chainRuntime', recording each transaction as it is reported.
deployOn :: Faults -> IORef Chain -> DeployRequest -> IO (Either DeployFailure Deployed)
deployOn faults chainRef =
    deployRegistry (chainRuntime faults chainRef) $ \landed ->
        modifyIORef' chainRef (\c -> c{chainReported = landed : chainReported c})

{- | The runtime of a deployment over a chain: reads answer from the outputs it
holds, a submission is accepted when it spends what exists and balances, and
the faults say what goes wrong.
-}
chainRuntime :: Faults -> IORef Chain -> RegistryRuntime
chainRuntime = chainRuntimeWith chainParameters

-- | The protocol parameters of a node whose ledger asks nothing of an output for its size.
freeOutputs :: PParams ConwayEra
freeOutputs = pricedParameters & ppCoinsPerUTxOByteL .~ CoinPerByte (compactCoinOrError (Coin 0))

-- | The same runtime, over a node that answers other protocol parameters.
chainRuntimeUnder :: PParams ConwayEra -> Faults -> IORef Chain -> RegistryRuntime
chainRuntimeUnder = chainRuntimeWith . const

-- | The runtime of a node that answers the protocol parameters the chain gives.
chainRuntimeWith :: (Chain -> PParams ConwayEra) -> Faults -> IORef Chain -> RegistryRuntime
chainRuntimeWith parameters faults chainRef =
    RegistryRuntime
        { rtNetwork = Testnet
        , rtUtxosAt = \address -> do
            touch
            chain <- readIORef chainRef
            pure
                [ output
                | output@(_, out) <- Map.toList (chainOutputs chain)
                , out ^. addrTxOutL == address
                ]
        , rtOutputs = \wanted -> do
            touch
            chain <- readIORef chainRef
            pure (Map.restrictKeys (chainOutputs chain) wanted)
        , rtTransactions = transactions
        , rtObserve = fail "a deployment reads no time"
        , rtNowMs = fail "a deployment reads no time"
        , rtValidityEnd = pure EndNotSet
        , rtWindowWithin = \_ -> pure Nothing
        , rtReached = \_ -> pure (NotReached 0)
        , rtBodyLife = pure Nothing
        , rtFunding = singularFundingRules
        , rtProviderOutage = providerOutage
        , rtStaged = False
        , rtRebuilt = \_ -> pure ()
        , rtSettle = settleByScript transactions
        }
  where
    transactions =
        TransactionRuntime
            { trQueryProtocolParams = touch >> (parameters <$> readIORef chainRef)
            , trEvaluate = \tx -> do
                touch
                n <- atomicModifyIORef' chainRef (\c -> (c{chainEvaluations = chainEvaluations c + 1}, chainEvaluations c))
                pure (distortEvaluationOf faults tx (distortEvaluation faults n (honestEvaluation tx)))
            , trForesee = \_ tx -> do
                touch
                pure (distortForeseen faults tx (honestEvaluation tx))
            , trSign = \tx -> touch >> pure (Right tx)
            , trSubmit = \tx -> do
                touch
                submit tx
            , trObserve = \txId -> do
                touch
                n <- atomicModifyIORef' chainRef (\c -> (c{chainObservations = chainObservations c + 1}, chainObservations c))
                when (Just n == failObservationAt faults) $
                    throwIO (userError ("transaction not seen settled: " <> show txId))
            }
    honestEvaluation tx =
        let Redeemers purposes = tx ^. witsTxL . rdmrsTxWitsL
         in Map.map (const (Right (ExUnits 1_000_000 400_000_000))) purposes
    touch = modifyIORef' chainRef (\c -> c{chainCalls = chainCalls c + 1})
    submit tx = do
        modifyIORef' chainRef (\c -> c{chainReportedAtSubmission = length (chainReported c) : chainReportedAtSubmission c})
        n <- atomicModifyIORef' chainRef (\c -> (c{chainSubmissions = chainSubmissions c + 1}, chainSubmissions c))
        chain <- readIORef chainRef
        if Just n == rejectSubmissionAt faults
            then pure (Rejected "the node refuses this transaction")
            else case refusal chain tx of
                Just reason -> pure (Rejected reason)
                Nothing -> do
                    let txId = transactionId tx
                        spent = tx ^. bodyTxL . inputsTxBodyL
                        made =
                            Map.fromList
                                [ (TxIn txId (TxIx ix), out)
                                | (ix, out) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
                                ]
                        accepted = length (chainAccepted chain)
                        chain' =
                            chain
                                { chainOutputs = Map.union made (Map.withoutKeys (chainOutputs chain) spent)
                                , chainAccepted = tx : chainAccepted chain
                                , chainRegistered = chainRegistered chain <> registrationsOf tx
                                }
                    modifyIORef' chainRef (const (afterAccepted faults accepted chain'))
                    pure (Submitted txId)

-- | A script to put in an output as a reference script: the application's, from the blueprint.
referenceCarrier :: Blueprint -> IO (Script ConwayEra)
referenceCarrier blueprint = do
    scripts <-
        either fail pure $
            registryScriptsOf testTerms (outputReferenceOf expectedSeedIn) blueprint
    pure (scriptOfProgram (artifactProgram (scriptsApplication scripts)))

-- | The reward account of the registration observer, the same for every registry deployed with these terms.
lifecycleAccount :: Blueprint -> IO AccountAddress
lifecycleAccount blueprint = do
    scripts <-
        either fail pure $
            registryScriptsOf testTerms (outputReferenceOf expectedSeedIn) blueprint
    pure $
        AccountAddress
            Testnet
            (AccountId (ScriptHashObj (artifactScriptHash (observerLifecycle (scriptsObservers scripts)))))

-- | The reward accounts a transaction registers.
registrationsOf :: ConwayTx -> Set AccountAddress
registrationsOf tx =
    Set.fromList
        [ AccountAddress Testnet (AccountId credential)
        | ConwayTxCertDeleg (ConwayRegCert credential _) <- toList (tx ^. bodyTxL . certsTxBodyL)
        ]

-- | Why the chain refuses a transaction, if it does.
refusal :: Chain -> ConwayTx -> Maybe ByteString
refusal chain tx
    | not (null unspent) = Just (BC.pack ("an input is not unspent: " <> intercalate ", " (map renderTxIn unspent)))
    | inputsCoin /= outputsCoin + paid + donation + deposits = Just "the transaction does not balance"
    | any (`Set.member` chainRegistered chain) (Set.toList (registrationsOf tx)) = Just "the credential is already registered"
    | paid < minimumFee = Just "the fee is below the minimum"
    | any belowMinimum (tx ^. bodyTxL . outputsTxBodyL) = Just "an output is below its minimum"
    | otherwise = Nothing
  where
    inputs = toList (tx ^. bodyTxL . inputsTxBodyL)
    unspent = filter (`Map.notMember` chainOutputs chain) inputs
    valueOf out = let Coin c = out ^. coinTxOutL in c
    inputsCoin = sum [valueOf out | ref <- inputs, Just out <- [Map.lookup ref (chainOutputs chain)]]
    outputsCoin = sum (map valueOf (toList (tx ^. bodyTxL . outputsTxBodyL)))
    Coin paid = tx ^. bodyTxL . feeTxBodyL
    Coin donation = tx ^. bodyTxL . treasuryDonationTxBodyL
    deposits =
        sum
            [ d
            | ConwayTxCertDeleg (ConwayRegCert _ (SJust (Coin d))) <- toList (tx ^. bodyTxL . certsTxBodyL)
            ]
    Coin minimumFee = estimateMinFeeTx pricedParameters tx 1 0 0
    belowMinimum out = valueOf out < let Coin least = getMinCoinTxOut pricedParameters out in least

-- ---------------------------------------------------------------------
-- The terms and the blueprint
-- ---------------------------------------------------------------------

-- | The terms the deployments of these tests are given, a test network's.
testTerms :: RegistryTerms
testTerms =
    RegistryTerms
        { registryCheckpointTerms =
            CheckpointTerms
                { termsNetwork = 0
                , termsDeposit = 1_000_000_000
                , termsFreezeBond = 5_000_000
                , termsPremium = 2_000_000
                , termsClaim = releaseClaimTerms
                }
        , registryParameters =
            ApplicationParameters
                { registrationCost = 1_000_000
                , minimumTip = 500_000
                , processTime = 90_000
                , bookingWidth = 5_000
                }
        , registryMinimumAda = 5_000_000
        , registryMaxEquivocators = Nothing
        , registryTerminationCarrier = 1_500_000
        }

-- | A payment key in the shape of a key file, to sign fixture transactions with: nothing on the in-memory chain checks it.
paymentKeyEnvelope :: Value
paymentKeyEnvelope =
    object
        [ "type" .= ("PaymentSigningKeyShelley_ed25519" :: String)
        , "description" .= ("Payment Signing Key" :: String)
        , "cborHex" .= ("5820" <> concat (replicate 32 "ab") :: String)
        ]

loadAttestedBlueprint :: IO Blueprint
loadAttestedBlueprint = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    loadBlueprint path >>= either fail pure

loadTestBlueprint :: IO Blueprint
loadTestBlueprint = do
    path <- getEnv "KERI_ATTESTED_BLUEPRINT"
    loadBlueprint path >>= either fail pure

requestFor :: Blueprint -> RegistryTerms -> DeployRequest
requestFor blueprint terms =
    DeployRequest
        { requestTerms = terms
        , requestBlueprint = blueprint
        , requestPayer = walletAddress
        , requestReferenceLovelace = Nothing
        }

-- | Run a deployment on a fresh chain.
runOn :: Faults -> Blueprint -> RegistryTerms -> [(TxIn, TxOut ConwayEra)] -> IO (Either DeployFailure Deployed, Chain)
runOn faults blueprint terms outputs = do
    chainRef <- newIORef (newChain outputs)
    outcome <- deployOn faults chainRef (requestFor blueprint terms)
    chain <- readIORef chainRef
    pure (outcome, chain)

-- ---------------------------------------------------------------------
-- The spec
-- ---------------------------------------------------------------------

spec :: Spec
spec = describe "#351 deploying a registry" $ do
    describe "the terms" $ do
        it "are refused by name, every one that applies" $ do
            let at f = testTerms{registryParameters = f (registryParameters testTerms)}
                checkpointAt f = testTerms{registryCheckpointTerms = f (registryCheckpointTerms testTerms)}
            refuseTerms testTerms `shouldBe` []
            refuseTerms (at (\p -> p{registrationCost = -1})) `shouldBe` [NegativeTerm "registration-cost"]
            refuseTerms (at (\p -> p{minimumTip = -1})) `shouldBe` [NegativeTerm "minimum-tip"]
            refuseTerms (at (\p -> p{processTime = -1})) `shouldBe` [NegativeTerm "process-time"]
            refuseTerms (at (\p -> p{bookingWidth = -1})) `shouldBe` [NegativeTerm "booking-width"]
            refuseTerms (checkpointAt (\c -> c{termsPremium = -1})) `shouldBe` [NegativeTerm "premium"]
            refuseTerms (checkpointAt (\c -> c{termsDeposit = 1})) `shouldBe` [DepositBelowFloor]
            refuseTerms (checkpointAt (\c -> c{termsFreezeBond = 1})) `shouldBe` [FreezeBondBelowFloor]
            refuseTerms (checkpointAt (\c -> c{termsNetwork = 2})) `shouldBe` [NetworkDiscriminatorNotZeroOrOne]
            refuseTerms testTerms{registryMinimumAda = 2_000_001} `shouldBe` [MinimumAdaNotTheCheckpoints]
            refuseTerms testTerms{registryTerminationCarrier = 4_500_001}
                `shouldBe` [TerminationCarrierExceedsMinimumAda]
            refuseTerms testTerms{registryTerminationCarrier = -1}
                `shouldBe` [NegativeTerm "termination-carrier"]
        it "are refused only when the scripts could not be derived from them either" $ do
            blueprint <- loadTestBlueprint
            let seed' = OutputReference (BS.replicate 32 0x33) 0
                variants =
                    [ testTerms
                    , testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsDeposit = 1}}
                    , testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsFreezeBond = 1}}
                    , testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = -1}}
                    , testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsNetwork = 16}}
                    , testTerms{registryMinimumAda = 3_000_000}
                    , testTerms{registryTerminationCarrier = 5_000_000}
                    , testTerms{registryTerminationCarrier = -5}
                    ]
            forM_ variants $ \terms ->
                null (refuseTerms terms)
                    `shouldBe` isRight (registryScriptsOf terms seed' blueprint)

    describe "the seed" $ do
        it "is the output of lovelace alone with the least lovelace of at least ten ada" $ do
            fmap fst (chooseSeed singularFundingRules walletOutputs) `shouldBe` Just expectedSeedIn
            fmap fst (chooseSeed singularFundingRules (reverse walletOutputs)) `shouldBe` Just expectedSeedIn
        it "does not exist in a wallet of dust and of outputs that hold a token" $
            fmap fst (chooseSeed singularFundingRules (take 2 walletOutputs)) `shouldBe` Nothing

    describe "a deployment that completes" $ beforeAll deployed $ do
        it "lands the ten transactions in order, the three policies before the checkpoint, the booking attestation policy published before the application, and reports each as it settles" $ \(outcome, chain) -> do
            result <- expectDeployed outcome
            map landedStep (deployedLanded result)
                `shouldBe` withChunkCertificate
                    [ PublishAttestation
                    , PublishApplication
                    , PublishState
                    , PublishHashProof
                    , PublishFactPolicy
                    , PublishChangePolicy
                    , PublishClaimPolicy
                    , PublishCheckpoint
                    , CreateRegistry
                    ]
            map landedTransaction (deployedLanded result)
                `shouldBe` map transactionId (reverse (chainAccepted chain))
            reverse (chainReported chain) `shouldBe` deployedLanded result
            -- each is reported before the next is submitted: at the n-th submission n are reported
            reverse (chainReportedAtSubmission chain) `shouldBe` [0 .. length (deployedLanded result) - 1]
        it "reports what each transaction paid and what it leaves locked, from the transaction itself" $ \(outcome, chain) -> do
            result <- expectDeployed outcome
            let transactions = reverse (chainAccepted chain)
                outputCoins tx = map coinOf (toList (tx ^. bodyTxL . outputsTxBodyL))
            map landedFee (deployedLanded result) `shouldBe` map fee transactions
            -- a publication locks its one published output; the change is not locked
            forM_ (take (length (deployedLanded result) - 1) (zip (deployedLanded result) transactions)) $ \(landed, tx) ->
                landedLocked landed `shouldBe` sum (take 1 (outputCoins tx))
            -- the genesis locks its state output, its locator and its configuration record
            map landedLocked (drop (length (deployedLanded result) - 1) (deployedLanded result))
                `shouldBe` [sum (take 3 (outputCoins (last transactions)))]
            -- the collateral posted is the lovelace of the outputs a transaction names, as they were when it was built
            let created =
                    Map.fromList walletOutputs
                        <> Map.fromList
                            [ (TxIn (transactionId tx) (TxIx ix), out)
                            | tx <- transactions
                            , (ix, out) <- zip [0 ..] (toList (tx ^. bodyTxL . outputsTxBodyL))
                            ]
                collateralValue tx =
                    sum
                        [ coinOf out
                        | ref <- toList (tx ^. bodyTxL . collateralInputsTxBodyL)
                        , Just out <- [Map.lookup ref created]
                        ]
            map landedCollateral (deployedLanded result) `shouldBe` map collateralValue transactions
            -- the nine publications name none; the genesis names one
            map landedCollateral (take 9 (deployedLanded result)) `shouldBe` replicate 9 0
            forM_ (drop 9 (deployedLanded result)) $ \landed ->
                landedCollateral landed `shouldSatisfy` (> 0)
        it "chooses the seed before it derives the scripts, and the genesis spends it as its one input of that kind" $ \(outcome, chain) -> do
            result <- expectDeployed outcome
            riSeed (deployedIdentity result) `shouldBe` outputReferenceOf expectedSeedIn
            let transactions = reverse (chainAccepted chain)
                spends tx = tx ^. bodyTxL . inputsTxBodyL
                (beforeGenesis, genesisOnly) = splitAt 9 transactions
            forM_ beforeGenesis $ \tx ->
                Set.member expectedSeedIn (spends tx) `shouldBe` False
            map (Set.member expectedSeedIn . spends) genesisOnly `shouldBe` [True]
            length (filter (Set.member expectedSeedIn . spends) transactions) `shouldBe` 1
        it "writes a release identity whose facts are the deployment's" $ \(outcome, _) -> do
            result <- expectDeployed outcome
            blueprint <- loadTestBlueprint
            let identity = deployedIdentity result
                seedRef = riSeed identity
            -- the scripts are derived again, from the seed the identity names
            scripts <-
                either fail pure $
                    registryScriptsOf testTerms seedRef blueprint
            riNetwork identity `shouldBe` 0
            rlApplicationPolicy (riRelease identity)
                `shouldBe` scriptHashBytes (artifactScriptHash (scriptsApplication scripts))
            rlApplicationCredential (riRelease identity) `shouldBe` rlApplicationPolicy (riRelease identity)
            rlStatePolicy (riRelease identity) `shouldBe` scriptsStateHash scripts
            rlStateProgram (riRelease identity) `shouldBe` scriptsStateHash scripts
            riCheckpointValidator identity
                `shouldBe` scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts))
            riDeposit identity `shouldBe` 1_000_000_000
            riFreezeBond identity `shouldBe` 5_000_000
            riPremium identity `shouldBe` 2_000_000
            riMinimumAda identity `shouldBe` 5_000_000
            riTerminationCarrier identity `shouldBe` 1_500_000
            riApplicationParameters identity `shouldBe` registryParameters testTerms
        it "records where the chain holds what the deployment published and created" $ \(outcome, chain) -> do
            result <- expectDeployed outcome
            blueprint <- loadTestBlueprint
            scripts <-
                either fail pure $
                    registryScriptsOf
                        testTerms
                        (riSeed (deployedIdentity result))
                        blueprint
            let record = deployedRecord result
                outputsNow = chainOutputs chain
                outputAt' (OutputReference transaction index) =
                    Map.lookup (TxIn (txIdOf transaction) (TxIx (fromInteger index))) outputsNow
                observers = scriptsObservers scripts
                holdsScript = carriesProgram outputsNow
            recordNetwork record `shouldBe` 0
            holdsScript (recordApplication record) (scriptsApplication scripts) `shouldBe` True
            holdsScript (recordAttestation record) (scriptsAttestation scripts) `shouldBe` True
            -- the new policy is told apart from the historical registration observer
            scriptHash (recordAttestation record) `shouldSatisfy` (/= scriptHashBytes (artifactScriptHash (observerLifecycle observers)))
            holdsScript (recordHashProof record) (observerHashProof observers) `shouldBe` True
            holdsScript (recordCheckpoint record) (scriptsCheckpoint scripts) `shouldBe` True
            fmap (^. referenceScriptTxOutL) (outputAt' (scriptOutput (recordState record)))
                `shouldBe` Just (SJust (scriptOfProgram (scriptsStateProgram scripts)))
            scriptHash (recordState record) `shouldBe` scriptsStateHash scripts
            -- the state output holds the state token in an empty state
            let registry = scriptsRegistry scripts
                stateOut = outputAt' (recordRegistryState record)
            fmap holdsTokenOf stateOut
                `shouldBe` Just [(statePolicyBytes scripts, seedName (riSeed (deployedIdentity result)) (rlApplicationPolicy (riRelease (deployedIdentity result))), 1)]
            fmap datumOf stateOut `shouldBe` Just (Just (PLC.Constr 0 [PLC.B (BS.replicate 32 0)]))
            registryName registry `shouldBe` seedName (riSeed (deployedIdentity result)) (rlApplicationPolicy (riRelease (deployedIdentity result)))
            -- the locator holds its token alone, at the state script, with the seed and the application the name opens
            let locatorOut = outputAt' (OutputReference (recordGenesis record) 1)
            fmap holdsTokenOf locatorOut
                `shouldBe` Just [(statePolicyBytes scripts, locatorTokenName registry, 1)]
            fmap datumOf locatorOut
                `shouldBe` Just (Just (locatorDatumData (riSeed (deployedIdentity result)) (rlApplicationPolicy (riRelease (deployedIdentity result)))))
            -- the configuration record carries the terms in the order of the Lean parameters, its retraction window zero
            let configurationDatum =
                    PLC.Constr
                        0
                        [ PLC.Constr 0 [PLC.I 1_000_000, PLC.I 500_000, PLC.I 90_000, PLC.I 0, PLC.I 5_000]
                        , PLC.Constr 1 [PLC.B (scriptHashBytes (artifactScriptHash (scriptsCheckpoint scripts)))]
                        ]
            fmap datumOf (outputAt' (recordConfiguration record)) `shouldBe` Just (Just configurationDatum)
            -- the configuration record holds its token
            let configurationOut = outputAt' (recordConfiguration record)
            fmap holdsTokenOf configurationOut
                `shouldBe` Just [(scriptHashBytes (artifactScriptHash (scriptsApplication scripts)), configurationTokenName registry, 1)]
            -- each transaction the record names is the one that did that step, and no other
            let idOf step =
                    [ transactionIdBytes (landedTransaction landed)
                    | landed <- deployedLanded result
                    , landedStep landed == step
                    ]
                txOf (OutputReference transaction _) = [transaction]
            [recordGenesis record] `shouldBe` idOf CreateRegistry
            txOf (scriptOutput (recordApplication record)) `shouldBe` idOf PublishApplication
            txOf (scriptOutput (recordState record)) `shouldBe` idOf PublishState
            txOf (scriptOutput (recordAttestation record)) `shouldBe` idOf PublishAttestation
            txOf (scriptOutput (recordHashProof record)) `shouldBe` idOf PublishHashProof
            txOf (scriptOutput (recordCheckpoint record)) `shouldBe` idOf PublishCheckpoint
            txOf (recordConfiguration record) `shouldBe` idOf CreateRegistry
            txOf (recordRegistryState record) `shouldBe` idOf CreateRegistry
            -- every output reference in the record is one the chain holds
            forM_
                [ scriptOutput (recordApplication record)
                , scriptOutput (recordState record)
                , scriptOutput (recordAttestation record)
                , scriptOutput (recordHashProof record)
                , scriptOutput (recordCheckpoint record)
                , recordConfiguration record
                , recordRegistryState record
                ]
                $ \ref -> outputAt' ref `shouldSatisfy` isJust
        it "tells the right script from a wrong one: the output the record names holds the applied program, and the hash-proof program in the attestation's output fails the same check" $ \(outcome, chain) -> do
            result <- expectDeployed outcome
            blueprint <- loadTestBlueprint
            scripts <-
                either fail pure $
                    registryScriptsOf testTerms (riSeed (deployedIdentity result)) blueprint
            let record = deployedRecord result
                outputsNow = chainOutputs chain
                attestation = recordAttestation record
                hashProof = observerHashProof (scriptsObservers scripts)
                attestationAt = txInOfOutputReference (scriptOutput attestation)
                swapped = Map.adjust (referenceScriptTxOutL .~ SJust (scriptOfProgram (artifactProgram hashProof))) attestationAt outputsNow
            carriesProgram outputsNow attestation (scriptsAttestation scripts) `shouldBe` True
            -- the record's hash is the attestation's, and the output carries another program
            Map.lookup attestationAt swapped `shouldSatisfy` (/= Map.lookup attestationAt outputsNow)
            carriesProgram swapped attestation (scriptsAttestation scripts) `shouldBe` False
            carriesProgram outputsNow attestation hashProof `shouldBe` False
        it "pays everything it holds out of one wallet: nothing but that wallet's outputs fund it" $ \(outcome, chain) -> do
            _ <- expectDeployed outcome
            let walletTotal = sum [coinOf out | (_, out) <- walletOutputs]
                chainTotal = sum [coinOf out | out <- Map.elems (chainOutputs chain)]
                fees = sum [fee tx | tx <- chainAccepted chain]
            chainTotal + fees `shouldBe` walletTotal

    describe "a wallet that already holds the reference outputs of an earlier deployment" $ do
        it "never takes one of them, or an output that carries a datum, as the seed, as funding or as collateral" $ do
            blueprint <- loadTestBlueprint
            carrier <- referenceCarrier blueprint
            let reference :: Word8 -> Coin -> (TxIn, TxOut ConwayEra)
                reference n coin =
                    (txInOf n 0, mkBasicTxOut walletAddress (inject coin) & referenceScriptTxOutL .~ SJust carrier)
                withDatum :: Word8 -> Coin -> (TxIn, TxOut ConwayEra)
                withDatum n coin =
                    (txInOf n 0, mkBasicTxOut walletAddress (inject coin) & datumTxOutL .~ mkInlineDatum (PLC.B "template"))
                carriers =
                    [ reference 0xd1 (Coin 18_150_000)
                    , reference 0xd2 (Coin 35_363_550)
                    , reference 0xd3 (Coin 46_026_490)
                    , reference 0xd4 (Coin 34_462_760)
                    , reference 0xd5 (ada 4_000)
                    , withDatum 0xd6 (ada 12)
                    , withDatum 0xd7 (ada 3_000)
                    ]
            (outcome, chain) <- runOn noFaults blueprint testTerms (walletOutputs <> carriers)
            result <- expectDeployed outcome
            -- the least output of lovelace alone above ten ada that carries nothing is the seed
            riSeed (deployedIdentity result) `shouldBe` outputReferenceOf expectedSeedIn
            let carried = Set.fromList (map fst carriers)
            forM_ (chainAccepted chain) $ \tx -> do
                Set.intersection carried (tx ^. bodyTxL . inputsTxBodyL) `shouldBe` Set.empty
                Set.intersection carried (tx ^. bodyTxL . collateralInputsTxBodyL) `shouldBe` Set.empty
            forM_ (Set.toList carried) $ \ref ->
                Map.member ref (chainOutputs chain) `shouldBe` True
        it "stops by name before any transaction when what is left cannot pay for the publications" $ do
            blueprint <- loadTestBlueprint
            carrier <- referenceCarrier blueprint
            -- the seed, 100 ada that carry nothing, and 5,000 ada in an output that carries a script
            let wallet =
                    [ (expectedSeedIn, mkBasicTxOut walletAddress (inject (ada 22)))
                    , (txInOf 0xe1 0, mkBasicTxOut walletAddress (inject (ada 100)))
                    , (txInOf 0xe2 0, mkBasicTxOut walletAddress (inject (ada 5_000)) & referenceScriptTxOutL .~ SJust carrier)
                    ]
            (outcome, chain) <- runOn noFaults blueprint testTerms wallet
            case outcome of
                Left failure -> case failureCause failure of
                    FundsBelowRequirement needed held _ -> do
                        held `shouldBe` 100_000_000
                        needed `shouldSatisfy` (> held)
                    other -> fail ("expected the funds named as too low, got " <> show other)
                Right _ -> fail "a deployment went on with funds that cannot pay for it"
            chainSubmissions chain `shouldBe` 0
        it "stops by name before any transaction when one output of lovelace alone is left, less the seed it makes" $ do
            blueprint <- loadTestBlueprint
            carrier <- referenceCarrier blueprint
            let wallet =
                    [ (expectedSeedIn, mkBasicTxOut walletAddress (inject (ada 22)))
                    , (txInOf 0xe2 0, mkBasicTxOut walletAddress (inject (ada 5_000)) & referenceScriptTxOutL .~ SJust carrier)
                    ]
            (outcome, chain) <- runOn noFaults blueprint testTerms wallet
            case outcome of
                Left failure -> case failureCause failure of
                    FundsBelowRequirement needed held _ -> do
                        -- the one output of lovelace alone makes the seed: what is left of it pays
                        held `shouldBe` 12_000_000
                        needed `shouldSatisfy` (> held)
                    other -> fail ("expected the funds named as too low, got " <> show other)
                Right _ -> fail "a deployment went on with nothing to pay with"
            chainSubmissions chain `shouldBe` 0

    describe "a deployment after another on the same network" $ do
        it "registers no stake credential, before or after another deployment, and publishes only the script the second seed changes" $ do
            blueprint <- loadTestBlueprint
            chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
            firstOutcome <- deployOn noFaults chainRef (requestFor blueprint testTerms)
            secondOutcome <- deployOn noFaults chainRef (requestFor blueprint testTerms)
            first <- expectDeployed firstOutcome
            second <- expectDeployed secondOutcome
            map landedStep (deployedLanded first) `shouldBe` stepsFor blueprint
            map landedStep (deployedLanded second) `shouldBe` [PublishCheckpoint, CreateRegistry]
            riSeed (deployedIdentity first) `shouldSatisfy` (/= riSeed (deployedIdentity second))
            chain <- readIORef chainRef
            length (chainAccepted chain) `shouldBe` 12
            forM_ (chainAccepted chain) $ \tx ->
                registrationsOf tx `shouldBe` Set.empty

    describe "a deployment run again with scripts the wallet already carries" $ do
        it "sends, after a stop at any transaction, only what the wallet does not carry, and records the outputs the first run made" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [1 .. 9] $ \landedBefore -> do
                chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
                stopped <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just landedBefore} chainRef (requestFor blueprint protectedTerms))
                (landedBefore, either (const False) isRight stopped) `shouldBe` (landedBefore, False)
                earlier <- reverse . chainAccepted <$> readIORef chainRef
                again <- deployOn noFaults chainRef (requestFor blueprint protectedTerms) >>= expectDeployed
                chain <- readIORef chainRef
                (landedBefore, map landedStep (deployedLanded again)) `shouldBe` (landedBefore, drop landedBefore (stepsFor blueprint))
                length (chainAccepted chain) `shouldBe` length (stepsFor blueprint)
                riSeed (deployedIdentity again) `shouldBe` outputReferenceOf expectedSeedIn
                take landedBefore (map snd (recordedScripts (deployedRecord again)))
                    `shouldBe` [TxIn (transactionId tx) (TxIx 0) | tx <- earlier]
                recordCarriesItsScripts blueprint protectedTerms chain again
        it "takes the lowest reference of two own outputs that carry one script, whatever they hold" $ do
            blueprint <- loadAttestedBlueprint
            state <- scriptFor blueprint protectedTerms PublishState
            let lower = txInOf 0x0b 0
                copies = [(txInOf 0x0c 0, copyAt walletAddress (ada 60) state), (lower, copyAt walletAddress (ada 90) state)]
            (outcome, chain) <- runOn noFaults blueprint protectedTerms (walletOutputs <> moreFunds <> copies)
            result <- expectDeployed outcome
            map landedStep (deployedLanded result) `shouldBe` filter (/= PublishState) (stepsFor blueprint)
            lookup PublishState (recordedScripts (deployedRecord result)) `shouldBe` Just lower
            recordCarriesItsScripts blueprint protectedTerms chain result
        it "uses only an own output that carries the script and nothing else: not another address's, one with a datum, or one with a token" $ do
            blueprint <- loadAttestedBlueprint
            attestation <- scriptFor blueprint protectedTerms PublishAttestation
            application <- scriptFor blueprint protectedTerms PublishApplication
            state <- scriptFor blueprint protectedTerms PublishState
            hashProof <- scriptFor blueprint protectedTerms PublishHashProof
            let plain = txInOf 0xf0 0
                odd' =
                    [ (txInOf 0x01 0, copyAt strangerAddress (ada 80) hashProof)
                    , (txInOf 0x02 0, copyAt walletAddress (ada 80) application & datumTxOutL .~ mkInlineDatum (PLC.B "mine"))
                    , (txInOf 0x03 0, copyAt walletAddress (ada 80) state & valueTxOutL .~ MaryValue (ada 80) oneToken)
                    , (txInOf 0x04 0, copyAt walletAddress (ada 80) attestation & datumTxOutL .~ mkInlineDatum (PLC.B "mine"))
                    ]
                oneToken = MultiAsset (Map.singleton (PolicyID (scriptHashOf 0x77)) (Map.singleton (AssetName (SBS.toShort "token")) 1))
            (outcome, chain) <- runOn noFaults blueprint protectedTerms (walletOutputs <> moreFunds <> odd' <> [(plain, copyAt walletAddress (ada 80) attestation)])
            result <- expectDeployed outcome
            map landedStep (deployedLanded result) `shouldBe` filter (/= PublishAttestation) (stepsFor blueprint)
            lookup PublishAttestation (recordedScripts (deployedRecord result)) `shouldBe` Just plain
            Set.intersection (Set.fromList (map snd (recordedScripts (deployedRecord result)))) (Set.fromList (map fst odd'))
                `shouldBe` Set.empty
            recordCarriesItsScripts blueprint protectedTerms chain result
        it "makes the seed of a wallet of one output in the first transaction it sends, carrying none of the scripts that name no seed, one of them, all but one, or all" $ do
            blueprint <- loadAttestedBlueprint
            let namesNoSeed = filter (`notElem` [PublishChangePolicy, PublishCheckpoint, CreateRegistry]) (stepsFor blueprint)
            scripts <- forM namesNoSeed $ \step -> (,) step <$> scriptFor blueprint protectedTerms step
            let numbered = zip [0x10 ..] scripts
            -- not all 128 subsets: the first transaction depends only on which scripts are still to be sent
            forM_ ([] : [[one] | one <- numbered] <> [filter (/= one) numbered | one <- numbered] <> [numbered]) $ \carried -> do
                let held = [step | (_, (step, _)) <- carried]
                    copies = [(txInOf n 0, copyAt walletAddress (ada 80) script) | (n, (_, script)) <- carried]
                    toSend = filter (`notElem` held) (stepsFor blueprint)
                (outcome, chain) <- runOn noFaults blueprint protectedTerms ((txInOf 0xa5 2, mkBasicTxOut walletAddress (inject (ada 5_000))) : copies)
                result <- expectDeployed outcome
                let sent = map (stepName . landedStep) (deployedLanded result)
                    (expected, seedOutput) = case filter (`notElem` held) namesNoSeed of
                        maker : _ -> (map stepName (maker : filter (/= maker) toSend), 1)
                        [] -> ("create-seed-output" : map stepName toSend, 0)
                (held, sent) `shouldBe` (held, expected)
                let transactions = reverse (chainAccepted chain)
                first <- maybe (fail "nothing was sent") pure (listToMaybe transactions)
                let seed = TxIn (transactionId first) (TxIx seedOutput)
                riSeed (deployedIdentity result) `shouldBe` outputReferenceOf seed
                map (Set.member seed . (^. bodyTxL . inputsTxBodyL)) transactions
                    `shouldBe` (replicate (length transactions - 1) False <> [True])
                recordCarriesItsScripts blueprint protectedTerms chain result
        it "asks only for what is still to be published" $ do
            blueprint <- loadAttestedBlueprint
            let carried = filter (`notElem` [PublishChangePolicy, CreateRegistry]) (stepsFor blueprint)
            scripts <- forM carried (scriptFor blueprint protectedTerms)
            let copies = [(txInOf n 0, copyAt walletAddress (ada 80) script) | (n, script) <- zip [0x10 ..] scripts]
                wallet amount =
                    (expectedSeedIn, mkBasicTxOut walletAddress (inject (ada 22)))
                        : (txInOf 0xe1 0, mkBasicTxOut walletAddress (inject (ada amount)))
                        : copies
            (outcome, _) <- runOn noFaults blueprint protectedTerms (wallet 150)
            result <- expectDeployed outcome
            map landedStep (deployedLanded result) `shouldBe` [PublishChangePolicy, CreateRegistry]
            (short, chain) <- runOn noFaults blueprint protectedTerms (wallet 30)
            let published = sum [landedLocked landed | landed <- deployedLanded result, landedStep landed /= CreateRegistry]
            either (Just . failureCause) (const Nothing) short `shouldBe` Just (FundsBelowRequirement published 30_000_000 (Just expectedSeedIn))
            chainSubmissions chain `shouldBe` 0
        it "stops, sending nothing more, when an output it was going to use is spent after it looked" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [PublishState, PublishHashProof] $ \step -> do
                script <- scriptFor blueprint protectedTerms step
                let held = txInOf 0x0b 0
                    spendIt accepted chain
                        | accepted == 0 = chain{chainOutputs = Map.delete held (chainOutputs chain)}
                        | otherwise = chain
                (outcome, chain) <- runOn noFaults{afterAccepted = spendIt} blueprint protectedTerms (walletOutputs <> moreFunds <> [(held, copyAt walletAddress (ada 80) script)])
                case outcome of
                    Left failure -> (step, failureCause failure) `shouldBe` (step, ReferenceVanished held)
                    Right _ -> fail ("a deployment went on over a spent output of " <> show step)
                chainSubmissions chain `shouldBe` 1
        it "publishes, for other terms, only the scripts those terms change" $ do
            blueprint <- loadAttestedBlueprint
            let other = protectedTerms{registryCheckpointTerms = (registryCheckpointTerms protectedTerms){termsDeposit = 2_000_000_000}}
            chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
            first <- deployOn noFaults chainRef (requestFor blueprint protectedTerms) >>= expectDeployed
            second <- deployOn noFaults chainRef (requestFor blueprint other) >>= expectDeployed
            chain <- readIORef chainRef
            held <- map snd <$> publicationsOf blueprint protectedTerms (riSeed (deployedIdentity first))
            wanted <- publicationsOf blueprint other (riSeed (deployedIdentity second))
            let new = [step | (step, script) <- wanted, script `notElem` held]
            new `shouldSatisfy` (\steps -> not (null steps) && length steps < length wanted)
            map landedStep (deployedLanded second) `shouldBe` (new <> [CreateRegistry])
            recordCarriesItsScripts blueprint other chain second
        it "publishes everything in a run that stages its transactions, whatever the wallet carries" $ do
            blueprint <- loadAttestedBlueprint
            let carried = filter (/= CreateRegistry) (stepsFor blueprint)
            scripts <- forM carried (scriptFor blueprint protectedTerms)
            let copies = [(txInOf n 0, copyAt walletAddress (ada 80) script) | (n, script) <- zip [0x10 ..] scripts]
            chainRef <- newIORef (newChain (walletOutputs <> moreFunds <> copies))
            outcome <- deployRegistry (chainRuntime noFaults chainRef){rtStaged = True} (\_ -> pure ()) (requestFor blueprint protectedTerms)
            result <- expectDeployed outcome
            map landedStep (deployedLanded result) `shouldBe` stepsFor blueprint

    describe "a deployment run again when the wallet's smallest output is no longer its seed" $ do
        let wallets =
                [ ("two outputs of 1000 ada", [1_000, 1_000])
                , ("400 and 500 ada", [400, 500])
                , ("20 and 485 ada", [20, 485])
                , ("one output", [5_000])
                ]
        forM_ wallets $ \(label, amounts) ->
            it ("sends, after a stop at any transaction, exactly what is missing, and pays for no script twice: " <> label) $ do
                blueprint <- loadAttestedBlueprint
                forM_ [1 .. 9] $ \landedBefore ->
                    void (stoppedAndRunAgain blueprint (walletOf amounts) [] [landedBefore])
        it "does so where the checkpoint validator is the only script derived from the seed" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [1 .. 9] $ \landedBefore -> do
                chainRef <- newIORef (newChain (walletOf [1_000, 1_000]))
                _ <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just landedBefore} chainRef (requestFor blueprint testTerms))
                again <- deployOn noFaults chainRef (requestFor blueprint testTerms) >>= expectDeployed
                chain <- readIORef chainRef
                (landedBefore, map landedStep (deployedLanded again)) `shouldBe` (landedBefore, drop landedBefore (stepsFor blueprint))
                (landedBefore, length (chainAccepted chain)) `shouldBe` (landedBefore, length (stepsFor blueprint))
        forM_ wallets $ \(label, amounts) ->
            it ("does so after two stops in a row: " <> label) $ do
                blueprint <- loadAttestedBlueprint
                forM_ [[1, 5], [3, 3], [6, 1], [6, 2], [7, 1], [8, 1]] $ \stops ->
                    void (stoppedAndRunAgain blueprint (walletOf amounts) [] stops)
        it "keeps to what its seed already has when a smaller output of ten ada arrives between the runs" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [1 .. 9] $ \landedBefore -> do
                let arrived = (txInOf 0x01 0, mkBasicTxOut walletAddress (inject (ada 10)))
                void (stoppedAndRunAgain blueprint (walletOf [20, 485]) [arrived] [landedBefore])
        it "keeps its seed when it is the only output of lovelace alone left, says the creation cannot be funded, and sends nothing" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [("nothing beside it" :: String, []), ("too little beside it", [ada 1])] $ \(beside, amounts) -> do
                chainRef <- newIORef (newChain (walletOf [20, 485]))
                _ <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just 9} chainRef (requestFor blueprint protectedTerms))
                let seed = txInOf 0xa5 0
                    dust = [(txInOf 0x01 n, mkBasicTxOut walletAddress (inject amount)) | (n, amount) <- zip [0 ..] amounts]
                    emptied chain = chain{chainOutputs = Map.union (Map.fromList dust) (Map.filterWithKey (\ref out -> ref == seed || out ^. referenceScriptTxOutL /= SNothing) (chainOutputs chain))}
                modifyIORef' chainRef emptied
                sent <- chainSubmissions <$> readIORef chainRef
                outcome <- deployOn noFaults chainRef (requestFor blueprint protectedTerms)
                after <- chainSubmissions <$> readIORef chainRef
                case outcome of
                    Left failure -> do
                        (beside, failureCause failure) `shouldBe` (beside, CreationUnfunded (sum [c | Coin c <- amounts]) seed)
                        (beside, after - sent) `shouldBe` (beside, 0)
                    Right _ -> fail ("a deployment was created with " <> beside)
        it "keeps its seed when it is the only output left and a script of it is still to publish: it names what the publications need" $ do
            blueprint <- loadAttestedBlueprint
            forM_ [7, 8] $ \landedBefore -> do
                chainRef <- newIORef (newChain (walletOf [20, 485]))
                _ <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just landedBefore} chainRef (requestFor blueprint protectedTerms))
                let kept ref out = ref == txInOf 0xa5 0 || out ^. referenceScriptTxOutL /= SNothing
                modifyIORef' chainRef (\chain -> chain{chainOutputs = Map.filterWithKey kept (chainOutputs chain)})
                sent <- chainSubmissions <$> readIORef chainRef
                outcome <- deployOn noFaults chainRef (requestFor blueprint protectedTerms)
                after <- chainSubmissions <$> readIORef chainRef
                case outcome of
                    Left failure -> case failureCause failure of
                        FundsBelowRequirement needed held _ -> do
                            (landedBefore, held, after - sent) `shouldBe` (landedBefore, 0, 0)
                            needed `shouldSatisfy` (> 0)
                            -- the person sees the ada in the wallet: it is the seed, and the words say why it does not count
                            unlines (renderFailure False failure) `shouldSatisfy` (("beside its seed " <> concat (replicate 32 "a5") <> "#0, which is set aside") `isInfixOf`)
                        other -> fail ("expected the publications named, got " <> show other)
                    Right _ -> fail "a deployment went on with nothing to pay with"
        it "takes no seed of another deployment's scripts when its own terms give other ones" $ do
            blueprint <- loadAttestedBlueprint
            let other = protectedTerms{registryCheckpointTerms = (registryCheckpointTerms protectedTerms){termsDeposit = 2_000_000_000}}
                wallet = walletOf [20, 1_500]
                arrived = (txInOf 0x01 0, mkBasicTxOut walletAddress (inject (ada 15)))
            chainRef <- newIORef (newChain wallet)
            _ <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just 9} chainRef (requestFor blueprint protectedTerms))
            modifyIORef' chainRef (\chain -> chain{chainOutputs = uncurry Map.insert arrived (chainOutputs chain)})
            theirs <- deployOn noFaults chainRef (requestFor blueprint other) >>= expectDeployed
            riSeed (deployedIdentity theirs) `shouldBe` outputReferenceOf (fst arrived)
            -- the first deployment still finds its seed, and has only its creation left to send
            again <- deployOn noFaults chainRef (requestFor blueprint protectedTerms) >>= expectDeployed
            riSeed (deployedIdentity again) `shouldBe` outputReferenceOf (txInOf 0xa5 0)
            map landedStep (deployedLanded again) `shouldBe` [CreateRegistry]

    describe "a deployment that does not begin" $ do
        it "refuses the terms before it asks the chain anything" $ do
            blueprint <- loadTestBlueprint
            let bad = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsDeposit = 1}}
            (outcome, chain) <- runOn noFaults blueprint bad walletOutputs
            outcome `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) (TermsRefused [DepositBelowFloor]))
            chainCalls chain `shouldBe` 0
        it "refuses a premium that cannot fund its own output, zero or one lovelace below the ledger's minimum, naming both, before any transaction" $ do
            blueprint <- loadTestBlueprint
            let required = largestPremiumOutputMinimum
            -- the minimum is the ledger's for the output, found here from the fixture parameters and not from the code under test
            required `shouldSatisfy` (> 0)
            required `shouldSatisfy` (< termsPremium (registryCheckpointTerms testTerms))
            forM_ [0, required - 1] $ \supplied -> do
                let low = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = supplied}}
                (outcome, chain) <- runOn noFaults blueprint low walletOutputs
                outcome `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) (TermsRefused [PremiumBelowOutputMinimum supplied required]))
                chainSubmissions chain `shouldBe` 0
        it "refuses a zero premium although the node's ledger asks nothing of an output, naming both amounts, before any output is asked for" $ do
            blueprint <- loadTestBlueprint
            let zero = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = 0}}
            chainRef <- newIORef (newChain walletOutputs)
            outcome <- deployRegistry (chainRuntimeUnder freeOutputs noFaults chainRef) (\_ -> pure ()) (requestFor blueprint zero)
            outcome `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) (TermsRefused [PremiumBelowOutputMinimum 0 1]))
            chain <- readIORef chainRef
            -- the protocol parameters were the only thing asked: no wallet output, no submission
            chainCalls chain `shouldBe` 1
            chainSubmissions chain `shouldBe` 0
        it "admits a premium of one lovelace where the node's ledger asks nothing of an output" $ do
            blueprint <- loadTestBlueprint
            let one = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = 1}}
            chainRef <- newIORef (newChain walletOutputs)
            outcome <- try @SomeException (deployRegistry (chainRuntimeUnder freeOutputs noFaults chainRef) (\_ -> pure ()) (requestFor blueprint one))
            -- the terms are admitted: whatever stops the deployment later (the chain of the fixture applying its own
            -- minimum refuses a transaction at the write), is no refusal of them
            let refusedTerms = case outcome of
                    Right (Left failure) | TermsRefused _ <- failureCause failure -> True
                    _ -> False
            refusedTerms `shouldBe` False
        it "admits a premium of exactly the ledger's minimum for its output, and the lovelace above it" $ do
            blueprint <- loadTestBlueprint
            forM_ [largestPremiumOutputMinimum, largestPremiumOutputMinimum + 1] $ \supplied -> do
                let at = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsPremium = supplied}}
                (outcome, chain) <- runOn noFaults blueprint at walletOutputs
                _ <- expectDeployed outcome
                chainSubmissions chain `shouldSatisfy` (> 0)
        it "refuses terms that name another network than the node's" $ do
            blueprint <- loadTestBlueprint
            let other = testTerms{registryCheckpointTerms = (registryCheckpointTerms testTerms){termsNetwork = 1}}
            (outcome, chain) <- runOn noFaults blueprint other walletOutputs
            outcome `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) (NetworkDisagrees 1))
            chainSubmissions chain `shouldBe` 0
        it "refuses, before any transaction, a run that needs a body to live longer than one built now does: a staged run, the whole run; else one transaction" $ do
            blueprint <- loadTestBlueprint
            let steps = fromIntegral (length (stepsFor blueprint))
            forM_ [(True, 2_500 * steps), (False, 2_500)] $ \(staged, need) -> do
                let deployWith life = do
                        chainRef <- newIORef (newChain walletOutputs)
                        outcome <- deployRegistry (chainRuntime noFaults chainRef){rtBodyLife = pure (Just life), rtStaged = staged} (\_ -> pure ()) (requestFor blueprint testTerms)
                        (,) outcome <$> readIORef chainRef
                (short, untouched) <- deployWith (need - 1)
                short `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) (WindowEndsTooSoon (need - 1) need))
                chainSubmissions untouched `shouldBe` 0
                (enough, _) <- deployWith need
                _ <- expectDeployed enough
                pure ()
        it "stops by name when the wallet holds no output to create the registry from" $ do
            blueprint <- loadTestBlueprint
            (outcome, chain) <- runOn noFaults blueprint testTerms (take 2 walletOutputs)
            outcome `shouldBe` Left (DeployFailure [] Nothing (stepsFor blueprint) NoSeedOutput)
            chainSubmissions chain `shouldBe` 0
        it "stops by name when the scripts cannot be derived from the blueprint, before any transaction" $ do
            (outcome, chain) <- runOn noFaults (Blueprint []) testTerms walletOutputs
            case outcome of
                Left failure -> do
                    failureLanded failure `shouldBe` []
                    failureStoppedAt failure `shouldBe` Nothing
                    case failureCause failure of
                        ScriptsRefused _ -> pure ()
                        other -> fail ("expected the scripts refused, got " <> show other)
                Right _ -> fail "scripts were derived from an empty blueprint"
            chainSubmissions chain `shouldBe` 0

    describe "joint-witness genesis" $ do
        let deployProtected = do
                blueprint <- loadAttestedBlueprint
                chain <- newIORef (newChain (walletOutputs <> moreFunds))
                result <- deployOn noFaults chain (requestFor blueprint testTerms{registryMaxEquivocators = Just 1}) >>= expectDeployed
                pure (blueprint, chain, result)
        it "publishes the protected change policy for the seed created from one fundable output" $ do
            blueprint <- loadAttestedBlueprint
            let funding = txInOf 0xa5 2
                terms = testTerms{registryMaxEquivocators = Just 1}
            chainRef <- newIORef (newChain [(funding, mkBasicTxOut walletAddress (inject (ada 5_000)))])
            result <- deployOn noFaults chainRef (requestFor blueprint terms) >>= expectDeployed
            chain <- readIORef chainRef
            let identity = deployedIdentity result
                record = deployedRecord result
                OutputReference firstPublication _ = scriptOutput (recordAttestation record)
            riSeed identity `shouldBe` OutputReference firstPublication 1
            map landedStep (deployedLanded result) `shouldBe` stepsFor blueprint
            protected <- either fail pure (deriveAttestedRegistryScripts terms (riSeed identity) blueprint)
            reference <- maybe (fail "missing change policy reference") pure (recordChangePolicy record)
            carriesProgram (chainOutputs chain) reference (attestationChange (attestedPolicies protected)) `shouldBe` True
        it "refuses a blueprint whose rule it cannot read before anything is sent from that output" $ do
            unreadable <- alteredBlueprint danglingReference
            let funding = [(txInOf 0xa5 2, mkBasicTxOut walletAddress (inject (ada 5_000)))]
            chainRef <- newIORef (newChain funding)
            outcome <- deployOn noFaults chainRef (requestFor unreadable testTerms{registryMaxEquivocators = Just 1})
            chain <- readIORef chainRef
            case outcome of
                Right _ -> fail "a registry was deployed from a blueprint whose rule cannot be read"
                Left failure -> do
                    failureLanded failure `shouldBe` []
                    failureStoppedAt failure `shouldBe` Nothing
                    case failureCause failure of
                        ScriptsRefused why -> do
                            why `shouldContain` T.unpack checkpointSpend
                            why `shouldContain` "does not define"
                        other -> fail ("expected the scripts refused, got " <> show other)
            chainSubmissions chain `shouldBe` 0
            chainReported chain `shouldBe` []
            chainAccepted chain `shouldBe` []
            chainOutputs chain `shouldBe` Map.fromList funding
        it "hands back, from that output, an identity whose deployment carries the rule of these sources" $ do
            blueprint <- loadAttestedBlueprint
            chainRef <- newIORef (newChain [(txInOf 0xa5 2, mkBasicTxOut walletAddress (inject (ada 5_000)))])
            result <- deployOn noFaults chainRef (requestFor blueprint testTerms{registryMaxEquivocators = Just 1}) >>= expectDeployed
            either (Left . show) (Right . deploymentRefutation) (deriveDeployment blueprint (deployedIdentity result))
                `shouldBe` Right AnyAcceptedRotation
        it "publishes the chunk-certificate policy and the proof policy as reference scripts, each in a transaction within the limit" $ do
            (blueprint, chainRef, result) <- deployProtected
            chain <- readIORef chainRef
            protected <- either fail pure (deriveAttestedRegistryScripts testTerms{registryMaxEquivocators = Just 1} (riSeed (deployedIdentity result)) blueprint)
            let record = deployedRecord result
                observers = scriptsObservers (attestedScripts protected)
            certificateReference <- maybe (fail "the record names no chunk-certificate policy") pure (recordChunkCertificate record)
            certificate <- maybe (fail "the blueprint derives no chunk-certificate policy") pure (observerChunkCertificate observers)
            carriesProgram (chainOutputs chain) certificateReference certificate `shouldBe` True
            carriesProgram (chainOutputs chain) (recordHashProof record) (observerHashProof observers) `shouldBe` True
            signed <- traverse (either (fail . show) pure . signWithPaymentKey paymentKeyEnvelope) (chainAccepted chain)
            [tx ^. sizeTxF | tx <- signed, toInteger (tx ^. sizeTxF) > publicationCeiling] `shouldBe` []
        it "commits the chosen bound to the inline datum at genesis" $ do
            (_, chainRef, result) <- deployProtected
            chain <- readIORef chainRef
            let reference = txInOfOutputReference (recordConfiguration (deployedRecord result))
                config = Map.lookup reference (chainOutputs chain) >>= datumOf
            case config of
                Just (PLC.Constr 2 [_, PLC.Constr 1 [PLC.B checkpoint], PLC.I bound]) -> do
                    checkpoint `shouldBe` riCheckpointValidator (deployedIdentity result)
                    bound `shouldBe` 1
                other -> fail ("expected a protected configuration, received " <> show other)
        it "authenticates the recorded bound when loading a deployment" $ do
            (blueprint, chainRef, result) <- deployProtected
            let load candidate = loadDeployment (chainRuntime noFaults chainRef) blueprint candidate (deployedRecord result)
                identity = deployedIdentity result
            load identity >>= (\result' -> isRight result' `shouldBe` True)
            load identity{riMaxEquivocators = Just 0} >>= (\result' -> isRight result' `shouldBe` False)
        it "fits every signed publication and the genesis in a transaction" $ do
            (_, chainRef, _) <- deployProtected
            chain <- readIORef chainRef
            signed <- traverse (either (fail . show) pure . signWithPaymentKey paymentKeyEnvelope) (chainAccepted chain)
            [tx ^. sizeTxF | tx <- signed, toInteger (tx ^. sizeTxF) > publicationCeiling] `shouldBe` []

    describe "a deployment of the attested generation" $ do
        it "publishes the two policies before the checkpoint's reference script, creates the registry, and registers no stake credential" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
            chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
            outcome <- deployOn noFaults chainRef (requestFor attested testTerms)
            outcomeOf <- expectDeployed outcome
            map landedStep (deployedLanded outcomeOf) `shouldBe` stepsFor attested
            chain <- readIORef chainRef
            length (chainAccepted chain) `shouldBe` length (stepsFor attested)
            forM_ (chainAccepted chain) $ \tx -> registrationsOf tx `shouldBe` Set.empty
            chainRegistered chain `shouldBe` Set.empty
            -- the record and the identity name the generation's scripts, the hashes of the derivation of the identity
            registry <-
                either fail pure $
                    deriveAttestedRegistryScripts testTerms (riSeed (deployedIdentity outcomeOf)) attested
            let scripts = attestedScripts registry
                policies = attestedPolicies registry
                record = deployedRecord outcomeOf
                hashOf = scriptHashBytes . artifactScriptHash
            riCheckpointValidator (deployedIdentity outcomeOf) `shouldBe` hashOf (scriptsCheckpoint scripts)
            fmap scriptHash (recordFactPolicy record) `shouldBe` Just (hashOf (attestationFact policies))
            fmap scriptHash (recordChangePolicy record) `shouldBe` Just (hashOf (attestationChange policies))
            scriptHash (recordCheckpoint record) `shouldBe` hashOf (scriptsCheckpoint scripts)
            -- each published output holds the reference script the record names
            forM_
                [ (recordFactPolicy record, attestationFact policies)
                , (recordChangePolicy record, attestationChange policies)
                ]
                $ \(reference, artifact) -> do
                    ScriptReference (OutputReference transaction index) hash <- maybe (fail "the record names no policy") pure reference
                    let ref = TxIn (TxId (unsafeMakeSafeHash (fromJust (hashFromBytes transaction)))) (TxIx (fromInteger index))
                    hash `shouldBe` hashOf artifact
                    fmap (^. referenceScriptTxOutL) (Map.lookup ref (chainOutputs chain))
                        `shouldBe` Just (SJust (scriptOfProgram (artifactProgram artifact)))
        it "records the signed sizes of its publications, each under the transaction size limit and each paying the fee its signed size costs" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
            let sizesOn blueprint = do
                    chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
                    _ <- deployOn noFaults chainRef (requestFor blueprint testTerms) >>= expectDeployed
                    chain <- readIORef chainRef
                    -- the in-memory runtime hands transactions back unsigned: each is signed here, by the code a
                    -- deployment signs with, with a payment key of this fixture, and measured as it is serialised
                    signed <- forM (reverse (chainAccepted chain)) $ \tx ->
                        either (fail . show) pure (signWithPaymentKey paymentKeyEnvelope tx)
                    forM_ signed $ \tx -> do
                        let Coin paid = tx ^. bodyTxL . feeTxBodyL
                            -- the signed transaction carries its witness: no allowance for one more
                            Coin required = estimateMinFeeTx pricedParameters tx 0 0 0
                        paid `shouldSatisfy` (>= required)
                    pure [tx ^. sizeTxF | tx <- signed]
            attestedSizes <- sizesOn attested
            -- one size per step, in order: the booking attestation, the application, the state script, the
            -- hash proof, the chunk-certificate policy, the fact policy, the change policy, the claim policy, the checkpoint validator, the genesis
            attestedSizes `shouldBe` [16_072, 11_847, 8_531, 10_335, 8_298, 11_711, 14_070, 10_080, 14_039, 1_271]
            -- the ceiling of a publication: the transaction size limit of the networks (16,384 bytes), which the in-memory chain does not enforce, less the margin a later small change to a script may use
            all ((<= publicationCeiling) . toInteger) attestedSizes `shouldBe` True
        let expectedAttested =
                [ ("booking attestation", 16_072)
                , ("application", 11_847)
                , ("state", 8_531)
                , ("checkpoint", 14_039)
                , ("hash proof", 10_335)
                , ("lifecycle observer", 13_993)
                , ("enforcement observer", 13_359)
                , ("entitlement observer", 5_326)
                , ("fact policy", 11_711)
                , ("change policy", 14_070)
                , ("claim policy", 10_080)
                ]
            -- the same scripts of a protected registry (joint witness confirmation): its change policy is the joint one
            expectedProtected = map (\(name, size) -> if name == "change policy" then ("joint change policy", 16_050) else (name, size)) expectedAttested
        forM_ [("a registry", Nothing, expectedAttested), ("a protected registry", Just 1, expectedProtected)] $ \(label, bound, expected) ->
            it ("publishes every script " <> label <> " can reach within the transaction size limit, those the deployment publishes and those it does not") $ do
                attested <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
                reachable <- reachableScripts attested bound
                -- the ceiling is the production one (the parameters' own, 16,384, less the margin) and nothing can raise it: a control may name a lower limit,
                -- to show which script the assertion below stops at, and a higher one is of no effect
                override <- fmap read <$> lookupEnv "KERI_PUBLICATION_LIMIT"
                let limit = maybe publicationCeiling (min publicationCeiling) override
                -- a control may add to the attested inventory the one script of the generation that is not reachable and does not fit
                -- (the advance observer of its blueprint), to show that the assertion stops at it
                extra <- lookupEnv "KERI_PUBLICATION_EXTRA"
                let oversized = [("advance observer, unreachable", artifactProgram (observerAdvance (scriptsObservers (reachableRegistry reachable)))) | extra == Just "attested-advance-observer"]
                sizes <- measuredPublications (map (\(name, program) -> (name, program)) (reachableScriptsOf reachable <> oversized))
                gateRefuses limit sizes `shouldBe` []
                sizes `shouldBe` expected
                -- the size and the margin of each, for the receipt
                forM_ sizes $ \(name, size) -> putStrLn ("publication of " <> label <> ": " <> name <> " " <> show size <> " bytes, margin " <> show (publicationCeiling - toInteger size) <> " under the ceiling, " <> show (16_384 - toInteger size) <> " under the limit")
                -- the advance observer is unreachable: no script of the registry carries its hash
                let carries hash program = hash `BS.isInfixOf` SBS.fromShort program
                    advanceHash = scriptHashBytes (artifactScriptHash (observerAdvance (scriptsObservers (reachableRegistry reachable))))
                map (carries advanceHash . snd) (reachableScriptsOf reachable) `shouldBe` map (const False) (reachableScriptsOf reachable)
        it "the gate stops at the protected change policy once a change brings it within the margin of the limit, and at no other script" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
            reachable <- reachableScripts attested (Just 1)
            sizes <- measuredPublications (reachableScriptsOf reachable)
            gateRefuses publicationCeiling sizes `shouldBe` []
            jointProgram <- maybe (fail "no joint change policy among the reachable scripts") pure (lookup "joint change policy" (reachableScriptsOf reachable))
            current <- maybe (fail "no joint change policy among the measured publications") pure (lookup "joint change policy" sizes)
            let
                -- the program grown until its signed publication is one byte inside the margin
                grow bytes = jointProgram <> SBS.pack (replicate bytes 0)
                inside = fromInteger (publicationCeiling - toInteger current) + 1
                reaching = fromInteger (publicationCeiling - toInteger current)
            grownSizes <- measuredPublications [("joint change policy", grow inside)]
            map fst (gateRefuses publicationCeiling grownSizes) `shouldBe` ["joint change policy"]
            -- one byte less and it is at the ceiling: the gate holds, which shows the refusal above is the margin and not the program
            atCeiling <- measuredPublications [("joint change policy", grow reaching)]
            gateRefuses publicationCeiling atCeiling `shouldBe` []
        it "is read back by the registry commands' loader from the files it wrote" $ do
            attested <- getEnv "KERI_ATTESTED_BLUEPRINT" >>= loadBlueprint >>= either fail pure
            chainRef <- newIORef (newChain (walletOutputs <> moreFunds))
            outcome <- deployOn noFaults chainRef (requestFor attested testTerms)
            outcomeOf <- expectDeployed outcome
            let identity = deployedIdentity outcomeOf
                record = deployedRecord outcomeOf
                runtime = chainRuntime noFaults chainRef
            loaded <- loadDeployment runtime attested identity record
            case loaded of
                Right found -> do
                    isJust (loadedPolicyReferences found) `shouldBe` True
                    isJust (deploymentPolicies (loadedDeployment found)) `shouldBe` True
                Left refused -> fail ("the loader refused the attested deployment: " <> show refused)
            -- a record that names no policies, with the attested blueprint and identity: refused
            bare <- loadDeployment runtime attested identity record{recordFactPolicy = Nothing, recordChangePolicy = Nothing}
            fromLeft (DeploymentDisagrees "loaded") bare
                `shouldBe` DeploymentDisagrees "the blueprint is of the attested generation, and the record names no attestation policies"
            -- the hashes of the record beside a reference to an output that does not carry the policy's script: a
            -- scriptless output (the configuration record) and the other policy's output, for each of the two
            factReference <- maybe (fail "the record names no fact policy") pure (recordFactPolicy record)
            changeReference <- maybe (fail "the record names no change policy") pure (recordChangePolicy record)
            let refusedAs name expected altered = do
                    result <- loadDeployment runtime attested identity altered
                    (name, fromLeft (DeploymentDisagrees "loaded") result) `shouldBe` (name :: String, DeploymentDisagrees expected)
                notCarrying which = "the output at the " <> which <> " policy reference does not carry the " <> which <> " policy's reference script"
            refusedAs "fact at a scriptless output" (notCarrying "fact") record{recordFactPolicy = Just factReference{scriptOutput = recordConfiguration record}}
            refusedAs "fact at the change policy's output" (notCarrying "fact") record{recordFactPolicy = Just factReference{scriptOutput = scriptOutput changeReference}}
            refusedAs "change at a scriptless output" (notCarrying "change") record{recordChangePolicy = Just changeReference{scriptOutput = recordConfiguration record}}
            refusedAs "change at the fact policy's output" (notCarrying "change") record{recordChangePolicy = Just changeReference{scriptOutput = scriptOutput factReference}}
            -- a record naming other policies than the blueprint derives: refused
            other <- loadDeployment runtime attested identity record{recordFactPolicy = fmap (\r -> r{scriptHash = BS.replicate 28 0}) (recordFactPolicy record)}
            fromLeft (DeploymentDisagrees "loaded") other
                `shouldBe` DeploymentDisagrees "the record names other attestation policies than the blueprint derives"
    describe "a deployment that stops" $ do
        it "stops at the node's refusal of the n-th transaction, for every n: the n before it landed and were reported, one submission more is made, and nothing after it" $ do
            blueprint <- loadTestBlueprint
            forM_ (zip [0 ..] (stepsFor blueprint)) $ \(n, step) -> do
                chainRef <- newIORef (newChain walletOutputs)
                outcome <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just n} chainRef (requestFor blueprint testTerms))
                chain <- readIORef chainRef
                case outcome of
                    Left stopped -> show stopped `shouldSatisfy` ((T.unpack (stepName step) <> " refused by the node") `isInfixOf`)
                    Right _ -> fail "a refused transaction was not reported"
                -- nothing is retried or resubmitted: one submission each, and the refused one
                chainSubmissions chain `shouldBe` n + 1
                length (chainAccepted chain) `shouldBe` n
                map landedStep (reverse (chainReported chain)) `shouldBe` take n (stepsFor blueprint)
                map landedTransaction (reverse (chainReported chain)) `shouldBe` map transactionId (reverse (chainAccepted chain))
        it "stops at a transaction the node took and whose settlement was not seen, for every n: it is named as accepted and never resubmitted, and no further step is built or sent" $ do
            blueprint <- loadTestBlueprint
            forM_ (zip [0 ..] (stepsFor blueprint)) $ \(n, _) -> do
                chainRef <- newIORef (newChain walletOutputs)
                outcome <- try @SomeException (deployOn noFaults{failObservationAt = Just n} chainRef (requestFor blueprint testTerms))
                chain <- readIORef chainRef
                unconfirmed <- maybe (fail "nothing was accepted") (pure . transactionId) (listToMaybe (chainAccepted chain))
                case outcome of
                    Left stopped -> show stopped `shouldSatisfy` ((T.unpack (renderTransactionId unconfirmed) <> " was accepted by the node, but waiting for its confirmation failed") `isInfixOf`)
                    Right _ -> fail "an unobserved transaction was not reported"
                chainSubmissions chain `shouldBe` n + 1
                length (chainAccepted chain) `shouldBe` n + 1
                -- the unconfirmed transaction is not reported as landed
                length (chainReported chain) `shouldBe` n
        it "stops by name, before the genesis, when the seed was spent after the deployment began" $ do
            blueprint <- loadTestBlueprint
            -- after the n-th accepted transaction something else spends the seed
            forM_ [0, 2, 4] $ \n -> do
                let spendSeed accepted chain
                        | accepted == n =
                            chain{chainOutputs = Map.delete expectedSeedIn (chainOutputs chain)}
                        | otherwise = chain
                (outcome, chain) <- runOn noFaults{afterAccepted = spendSeed} blueprint testTerms walletOutputs
                case outcome of
                    Right _ -> fail "a deployment went on without its seed"
                    Left failure -> do
                        failureCause failure `shouldBe` SeedSpent (outputReferenceOf expectedSeedIn)
                        failureStoppedAt failure `shouldBe` Just CreateRegistry
                        map landedStep (failureLanded failure) `shouldBe` take 9 (stepsFor blueprint)
                        failureNotLanded failure `shouldBe` [CreateRegistry]
                        map landedTransaction (failureLanded failure)
                            `shouldBe` map transactionId (reverse (chainAccepted chain))
                length (chainAccepted chain) `shouldBe` 9
        it "leaves the seed unspent by every publication even when it is the largest output the wallet holds" $ do
            blueprint <- loadTestBlueprint
            -- the seed is the one output of lovelace alone above ten ada: it is also the first the publications would take
            let token n =
                    MaryValue
                        (ada 120)
                        ( MultiAsset
                            ( Map.singleton
                                (PolicyID (scriptHashOf 0x78))
                                (Map.singleton (AssetName (SBS.toShort "token")) n)
                            )
                        )
                largest =
                    [ (expectedSeedIn, mkBasicTxOut walletAddress (inject (ada 5_000)))
                    , (txInOf 0xb1 0, mkBasicTxOut walletAddress (token 1))
                    , (txInOf 0xb2 0, mkBasicTxOut walletAddress (token 1))
                    , (txInOf 0xb3 0, mkBasicTxOut walletAddress (token 1))
                    , (txInOf 0xb4 0, mkBasicTxOut walletAddress (token 1))
                    , (txInOf 0xb5 0, mkBasicTxOut walletAddress (inject (ada 8)))
                    , (txInOf 0xb6 0, mkBasicTxOut walletAddress (inject (ada 8)))
                    ]
            chainRef <- newIORef (newChain largest)
            -- whether the deployment completes is not the question (the funds run out at the last publication, which the write path reports as a refusal of the node): nothing that it submits spends the seed
            _ <- try @SomeException (deployOn noFaults chainRef (requestFor blueprint testTerms))
            chain <- readIORef chainRef
            length (chainAccepted chain) `shouldSatisfy` (>= 6)
            Map.member expectedSeedIn (chainOutputs chain) `shouldBe` True
            forM_ (chainAccepted chain) $ \tx ->
                Set.member expectedSeedIn (tx ^. bodyTxL . inputsTxBodyL) `shouldBe` False
        it "refuses an evaluation that does not answer for the purposes it declared, without submitting that transaction" $ do
            blueprint <- loadTestBlueprint
            -- the evaluation of the genesis, the one transaction of the deployment that runs a script
            forM_ [(0 :: Int, CreateRegistry, 9)] $ \(n, step, landedCount) -> do
                (outcome, chain) <- runOn noFaults{distortEvaluation = \k m -> if k == n then Map.empty else m} blueprint testTerms walletOutputs
                case outcome of
                    Right _ -> fail "an evaluation that answered for nothing was accepted"
                    Left failure -> do
                        failureStoppedAt failure `shouldBe` Just step
                        case failureCause failure of
                            PurposesDiffer _ -> pure ()
                            other -> fail ("expected the purposes named as different, got " <> show other)
                length (chainAccepted chain) `shouldBe` landedCount
        it "names the purpose the node's evaluation fails" $ do
            blueprint <- loadTestBlueprint
            (outcome, chain) <-
                runOn
                    noFaults{distortEvaluation = \_ -> Map.map (const (Left (UnknownTxIn (txInOf 0xee 0))))}
                    blueprint
                    testTerms
                    walletOutputs
            case outcome of
                Left failure -> do
                    failureStoppedAt failure `shouldBe` Just CreateRegistry
                    case failureCause failure of
                        EvaluationFailed message -> message `shouldSatisfy` ("UnknownTxIn" `isInfixOf`)
                        other -> fail ("expected an evaluation failure, got " <> show other)
                Right _ -> fail "a failing evaluation was accepted"
            length (chainAccepted chain) `shouldBe` 9
    describe "#918 the units the genesis declares, and the evaluation of the genesis as it is declared" $ do
        let genesisOf chain = case filter (not . Map.null . declaredBy) (chainAccepted chain) of
                [genesis] -> genesis
                other -> error ("not one transaction that runs a script: " <> show (length other))
            -- the node measures this total of memory for the genesis, shared by its purposes (the limit of these tests is 14,000,000)
            measuredNear total k answer =
                if k == 0
                    then Map.map (const (Right (ExUnits (total `div` fromIntegral (Map.size answer)) 400_000_000))) answer
                    else answer
        it "declares the genesis within the limits of a transaction when the units measured for it fit and the margin would not" $ do
            blueprint <- loadTestBlueprint
            (outcome, chain) <- runOn noFaults{distortEvaluation = measuredNear 13_500_000} blueprint testTerms walletOutputs
            either (fail . unlines . renderFailure False) (const (pure ())) outcome
            let declared = Map.elems (declaredBy (genesisOf chain))
                perPurpose = 13_500_000 `div` fromIntegral (length declared)
            sum [memory | ExUnits memory _ <- declared] `shouldSatisfy` (<= 14_000_000)
            forM_ declared $ \(ExUnits memory steps) -> do
                memory `shouldSatisfy` (>= perPurpose)
                steps `shouldBe` 440_000_000
        it "refuses units that do not fit as it always has, without submitting the genesis" $ do
            blueprint <- loadTestBlueprint
            (outcome, chain) <- runOn noFaults{distortEvaluation = measuredNear 14_500_000} blueprint testTerms walletOutputs
            case outcome of
                Left failure -> do
                    failureStoppedAt failure `shouldBe` Just CreateRegistry
                    unlines (renderFailure False failure) `shouldSatisfy` ("budget-exceeded" `isInfixOf`)
                Right _ -> fail "units over the limit were accepted"
            length (chainAccepted chain) `shouldBe` 9
        it "refuses the genesis, submitting nothing of it, when the node finds that it needs more than it declares" $ do
            blueprint <- loadTestBlueprint
            (outcome, chain) <-
                runOn noFaults{distortEvaluationOf = \tx -> if atMeasuredWithMargin tx then needsOneMore tx else id} blueprint testTerms walletOutputs
            case outcome of
                Left failure -> do
                    failureStoppedAt failure `shouldBe` Just CreateRegistry
                    let said = unlines (renderFailure False failure)
                    said `shouldSatisfy` ("units-under-declared" `isInfixOf`)
                    -- what the purpose needs and what it declares, each in memory and in steps
                    said `shouldSatisfy` ("1100001 memory and 440000000 steps" `isInfixOf`)
                    said `shouldSatisfy` ("1100000 memory and 440000000 steps" `isInfixOf`)
                Right _ -> fail "a genesis that needs more than it declares was accepted"
            length (chainAccepted chain) `shouldBe` 9
        it "refuses the genesis whose margin was brought down to the limit when the node finds that it needs one more than it declares, though that is less than the whole margin" $ do
            blueprint <- loadTestBlueprint
            -- the purposes of the genesis, from a deployment at the units this node measures
            (_, honestChain) <- runOn noFaults blueprint testTerms walletOutputs
            let purposes = fromIntegral (Map.size (declaredBy (genesisOf honestChain)))
                perPurpose = 13_500_000 `div` purposes
                wholeMargin = perPurpose + (perPurpose + 9) `div` 10
                measuredTwice k answer = if k <= 1 then measuredNear 13_500_000 (0 :: Int) answer else answer
            (outcome, chain) <-
                runOn
                    noFaults{distortEvaluation = measuredTwice, distortEvaluationOf = needsOneMoreThanDeclared}
                    blueprint
                    testTerms
                    walletOutputs
            case outcome of
                Left failure -> do
                    failureStoppedAt failure `shouldBe` Just CreateRegistry
                    let said = unlines (renderFailure False failure)
                    said `shouldSatisfy` ("units-under-declared" `isInfixOf`)
                    -- what it declares is the margin the limit left; what it needs is one more, still below the whole margin
                    let declares = fromMaybe 0 (memoryStatedAfter "declares" said)
                        needs = fromMaybe 0 (memoryStatedAfter "needs" said)
                    declares `shouldSatisfy` (>= perPurpose)
                    declares `shouldSatisfy` (< wholeMargin)
                    needs `shouldBe` declares + 1
                Right _ -> fail "a genesis that needs more than it declares was accepted"
            length (chainAccepted chain) `shouldBe` 9
        it "names, when the evaluation at the declared units leaves a purpose unanswered, over-asks another and answers one not declared, each of the three" $ do
            blueprint <- loadTestBlueprint
            (_, honestChain) <- runOn noFaults blueprint testTerms walletOutputs
            let purposes = map purposeName (Map.keys (declaredBy (genesisOf honestChain)))
            (outcome, chain) <-
                runOn
                    noFaults{distortEvaluationOf = \tx -> if atMeasuredWithMargin tx then missingOverAndExtra tx else id}
                    blueprint
                    testTerms
                    walletOutputs
            case outcome of
                Left failure -> do
                    failureStoppedAt failure `shouldBe` Just CreateRegistry
                    let said = unlines (renderFailure False failure)
                    said `shouldSatisfy` ("purposes-differ" `isInfixOf`)
                    case purposes of
                        first : second : _ -> do
                            said `shouldSatisfy` ((first <> " declares 1100000 memory and 440000000 steps and was not answered") `isInfixOf`)
                            said `shouldSatisfy` ((second <> " needs 1100001 memory and 440000000 steps, and the transaction declares 1100000 memory and 440000000 steps") `isInfixOf`)
                        _ -> fail ("a genesis of fewer than two purposes: " <> show purposes)
                    said `shouldSatisfy` ((purposeName extraPurpose <> " was answered and is not declared") `isInfixOf`)
                    said `shouldSatisfy` (not . ("fromList" `isInfixOf`))
                Right _ -> fail "a genesis whose evaluation left a purpose unanswered was accepted"
            length (chainAccepted chain) `shouldBe` 9
        it "refuses the genesis when its evaluation at the declared units answers for other purposes, or fails a purpose" $ do
            blueprint <- loadTestBlueprint
            forM_
                [ ("other purposes" :: String, const Map.empty, \case PurposesDiffer _ -> True; _ -> False)
                , ("a failing purpose", Map.map (const (Left (UnknownTxIn (txInOf 0xee 0)))), \case EvaluationFailed _ -> True; _ -> False)
                ]
                $ \(label, answer, expected) -> do
                    (outcome, chain) <-
                        runOn noFaults{distortEvaluationOf = \tx -> if atMeasuredWithMargin tx then answer else id} blueprint testTerms walletOutputs
                    case outcome of
                        Left failure -> do
                            failureStoppedAt failure `shouldBe` Just CreateRegistry
                            (label, expected (failureCause failure)) `shouldBe` (label, True)
                        Right _ -> fail (label <> ": a genesis refused at its declared units was accepted")
                    length (chainAccepted chain) `shouldBe` 9
  where
    deployed = do
        blueprint <- loadTestBlueprint
        runOn noFaults blueprint testTerms walletOutputs

{- | The terms of a protected registry, as the command's are.
| A wallet of outputs of lovelace alone that hold so many ada each.
-}
walletOf :: [Integer] -> [(TxIn, TxOut ConwayEra)]
walletOf amounts = [(txInOf n 0, mkBasicTxOut walletAddress (inject (ada amount))) | (n, amount) <- zip [0xa5 ..] amounts]

{- | Run a protected deployment that is stopped after each of the given numbers of further transactions in turn, let the
outputs arrive after the first stop, and run it to the end. Every transaction of a deployment is then on the chain once,
so no script was paid for twice.
-}
stoppedAndRunAgain :: Blueprint -> [(TxIn, TxOut ConwayEra)] -> [(TxIn, TxOut ConwayEra)] -> [Int] -> IO Deployed
stoppedAndRunAgain blueprint wallet arrivals stops = do
    chainRef <- newIORef (newChain wallet)
    forM_ (zip [0 :: Int ..] stops) $ \(run, more) -> do
        sent <- chainSubmissions <$> readIORef chainRef
        stopped <- try @SomeException (deployOn noFaults{rejectSubmissionAt = Just (sent + more)} chainRef (requestFor blueprint protectedTerms))
        (stops, run, either (const False) isRight stopped) `shouldBe` (stops, run, False)
        when (run == 0) $
            modifyIORef' chainRef (\chain -> chain{chainOutputs = Map.union (Map.fromList arrivals) (chainOutputs chain)})
    outcome <- deployOn noFaults chainRef (requestFor blueprint protectedTerms)
    deployed <- either (\failure -> fail (show (stops, map fst wallet, failureCause failure))) pure outcome
    chain <- readIORef chainRef
    (stops, map landedStep (deployedLanded deployed)) `shouldBe` (stops, drop (sum stops) (stepsFor blueprint))
    (stops, length (chainAccepted chain)) `shouldBe` (stops, length (stepsFor blueprint))
    recordCarriesItsScripts blueprint protectedTerms chain deployed
    pure deployed

protectedTerms :: RegistryTerms
protectedTerms = testTerms{registryMaxEquivocators = Just 1}

-- | The script each publication of a deployment carries, in the order of the steps, for the registry of a seed.
publicationsOf :: Blueprint -> RegistryTerms -> OutputReference -> IO [(Step, Script ConwayEra)]
publicationsOf blueprint terms seed = do
    registry <- either fail pure (deriveAttestedRegistryScripts terms seed blueprint)
    let scripts = attestedScripts registry
        policies = attestedPolicies registry
        observers = scriptsObservers scripts
        of' = scriptOfProgram . artifactProgram
    certificate <- maybe (fail "the blueprint has no chunk-certificate policy") pure (observerChunkCertificate observers)
    pure
        [ (PublishAttestation, of' (scriptsAttestation scripts))
        , (PublishApplication, of' (scriptsApplication scripts))
        , (PublishState, scriptOfProgram (scriptsStateProgram scripts))
        , (PublishHashProof, of' (observerHashProof observers))
        , (PublishChunkCertificate, of' certificate)
        , (PublishFactPolicy, of' (attestationFact policies))
        , (PublishChangePolicy, of' (attestationChange policies))
        , (PublishClaimPolicy, of' (scriptsClaim scripts))
        , (PublishCheckpoint, of' (scriptsCheckpoint scripts))
        ]

-- | The script one step publishes for the registry created from the fixture's seed.
scriptFor :: Blueprint -> RegistryTerms -> Step -> IO (Script ConwayEra)
scriptFor blueprint terms step =
    publicationsOf blueprint terms (outputReferenceOf expectedSeedIn)
        >>= maybe (fail ("no script is published by " <> show step)) pure . lookup step

-- | An output of an address that carries a script and holds the given lovelace.
copyAt :: Addr -> Coin -> Script ConwayEra -> TxOut ConwayEra
copyAt address coin script = mkBasicTxOut address (inject coin) & referenceScriptTxOutL .~ SJust script

-- | An address of another payment key.
strangerAddress :: Addr
strangerAddress =
    Addr Testnet (KeyHashObj (KeyHash (fromJust (hashFromBytes (BS.replicate 28 0x22))))) StakeRefNull

-- | The output a record names for each publication, in the order of the steps.
recordedScripts :: ReferenceRecord -> [(Step, TxIn)]
recordedScripts record =
    [ (step, txInOfOutputReference (scriptOutput reference))
    | (step, Just reference) <-
        [ (PublishAttestation, Just (recordAttestation record))
        , (PublishApplication, Just (recordApplication record))
        , (PublishState, Just (recordState record))
        , (PublishHashProof, Just (recordHashProof record))
        , (PublishChunkCertificate, recordChunkCertificate record)
        , (PublishFactPolicy, recordFactPolicy record)
        , (PublishChangePolicy, recordChangePolicy record)
        , (PublishClaimPolicy, recordClaimPolicy record)
        , (PublishCheckpoint, Just (recordCheckpoint record))
        ]
    ]

-- | Every output the record names is one the chain holds, at the wallet, carrying the script of its step for the registry's own seed.
recordCarriesItsScripts :: Blueprint -> RegistryTerms -> Chain -> Deployed -> IO ()
recordCarriesItsScripts blueprint terms chain result = do
    scripts <- publicationsOf blueprint terms (riSeed (deployedIdentity result))
    [ (step, fmap (\out -> (out ^. addrTxOutL, out ^. referenceScriptTxOutL)) (Map.lookup reference (chainOutputs chain)))
      | (step, reference) <- recordedScripts (deployedRecord result)
      ]
        `shouldBe` [(step, Just (walletAddress, SJust script)) | (step, script) <- scripts]

moreFunds :: [(TxIn, TxOut ConwayEra)]
moreFunds =
    [ (txInOf 0xc1 0, mkBasicTxOut walletAddress (inject (ada 6_000)))
    , (txInOf 0xc2 0, mkBasicTxOut walletAddress (inject (ada 25)))
    ]

-- ---------------------------------------------------------------------
-- Small helpers
-- ---------------------------------------------------------------------

{- | The ledger's minimum for an output that pays a premium to the payee that makes it largest: a base address of two
script credentials, holding lovelace alone and the repayment datum that names a spent checkpoint at the largest output index. Found here from the fixture parameters by settling the size the minimum
itself makes the output.
-}
largestPremiumOutputMinimum :: Integer
largestPremiumOutputMinimum = settle (settle (settle 0))
  where
    largest = Addr Testnet (ScriptHashObj (scriptHashOf 0x01)) (StakeRefBase (ScriptHashObj (scriptHashOf 0x02)))
    settle coin =
        let tagged = mkBasicTxOut largest (inject (Coin coin)) & datumTxOutL .~ mkInlineDatum (repaymentDatum (PLC.Constr 0 [PLC.B (BS.replicate 32 0), PLC.I 65_535])) :: TxOut ConwayEra
            Coin least = getMinCoinTxOut pricedParameters tagged
         in max coin least

expectDeployed :: Either DeployFailure Deployed -> IO Deployed
expectDeployed = either (fail . ("the deployment stopped: " <>) . show) pure

coinOf :: TxOut ConwayEra -> Integer
coinOf out = let Coin c = out ^. coinTxOutL in c

fee :: ConwayTx -> Integer
fee tx = let Coin c = tx ^. bodyTxL . feeTxBodyL in c

datumOf :: TxOut ConwayEra -> Maybe PLC.Data
datumOf out = case out ^. datumTxOutL of
    Datum binary -> let Data plc = binaryDataToData binary in Just plc
    _ -> Nothing

holdsTokenOf :: TxOut ConwayEra -> [(ByteString, ByteString, Integer)]
holdsTokenOf out =
    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
     in [ (hashBytesOf policy, nameBytes name, quantity)
        | (policy, names) <- Map.toList assets
        , (name, quantity) <- Map.toList names
        ]

statePolicyBytes :: RegistryScripts -> ByteString
statePolicyBytes = scriptsStateHash

txIdOf :: ByteString -> TxId
txIdOf = TxId . unsafeMakeSafeHash . fromJust . hashFromBytes

transactionIdBytes :: TxId -> ByteString
transactionIdBytes = hashToBytes . extractHash . unTxId

hashBytesOf :: PolicyID -> ByteString
hashBytesOf (PolicyID (ScriptHash hash)) = hashToBytes hash

nameBytes :: AssetName -> ByteString
nameBytes (AssetName name) = SBS.fromShort name

{- | Whether the output a script reference names carries exactly the applied program of the artifact, and the
reference names its hash: the hash alone, or some script, is not the program.
-}
carriesProgram :: Map TxIn (TxOut ConwayEra) -> ScriptReference -> ScriptArtifact -> Bool
carriesProgram outputs reference artifact =
    case Map.lookup (txInOfOutputReference (scriptOutput reference)) outputs of
        Just out ->
            out ^. referenceScriptTxOutL == SJust (scriptOfProgram (artifactProgram artifact))
                && scriptHash reference == scriptHashBytes (artifactScriptHash artifact)
        Nothing -> False

txInOfOutputReference :: OutputReference -> TxIn
txInOfOutputReference (OutputReference transaction index) =
    TxIn (txIdOf transaction) (TxIx (fromInteger index))

{- | The same parameters with a price on the scripts a transaction reads by reference, 44 lovelace per byte as preprod
charges them, so that a fee follows the reference scripts a transaction resolves.
-}
chargedParameters :: PParams ConwayEra
chargedParameters = pricedParameters & ppMinFeeRefScriptCostPerByteL .~ fromJust (boundRational 44)

{- | The bytes a signed publication keeps under the transaction size limit, so that the next small change to a script fails here and not
at a deployment.
-}
publicationMargin :: Integer
publicationMargin = 128

-- | The size a signed publication may reach: the limit of the parameters, less the margin.
publicationCeiling :: Integer
publicationCeiling = fromIntegral (pricedParameters ^. ppMaxTxSizeL) - publicationMargin

-- | The scripts a registry can reach, as a deployment derives them, with the registry they are of.
data Reachable = Reachable
    { reachableRegistry :: RegistryScripts
    , reachableScriptsOf :: [(String, SBS.ShortByteString)]
    }

{- | Every script a registry reaches, those the deployment publishes and those it does not, of the ordinary registry or of one that requires
joint witness confirmation (the bound names the protected one).
-}
reachableScripts :: Blueprint -> Maybe Natural -> IO Reachable
reachableScripts blueprint bound = do
    let reference = OutputReference (BS.replicate 32 0x77) 0
    new <- either fail pure (deriveAttestedRegistryScripts testTerms{registryMaxEquivocators = bound} reference blueprint)
    let scripts = attestedScripts new
        policies = attestedPolicies new
        observer name pick = (name, artifactProgram (pick (scriptsObservers scripts)))
    -- the checkpoint applies the change policy and the enforcement and entitlement observers:
    -- the advance observer is applied by no script of it
    pure
        Reachable
            { reachableRegistry = scripts
            , reachableScriptsOf =
                [ ("booking attestation", artifactProgram (scriptsAttestation scripts))
                , ("application", artifactProgram (scriptsApplication scripts))
                , ("state", scriptsStateProgram scripts)
                , ("checkpoint", artifactProgram (scriptsCheckpoint scripts))
                , observer "hash proof" observerHashProof
                , observer "lifecycle observer" observerLifecycle
                , observer "enforcement observer" observerEnforcement
                , observer "entitlement observer" observerEntitlement
                , ("fact policy", artifactProgram (attestationFact policies))
                , (if isJust bound then "joint change policy" else "change policy", artifactProgram (attestationChange policies))
                , ("claim policy", artifactProgram (scriptsClaim scripts))
                ]
            }

-- | The signed size of the publication of each script as a reference script, signed as a deployment signs, as it is serialised.
measuredPublications :: [(String, SBS.ShortByteString)] -> IO [(String, Int)]
measuredPublications = traverse (\(name, program) -> (,) name <$> publicationOf program)
  where
    payer = Payer walletAddress (walletOutputs <> moreFunds) singularFundingRules
    publicationOf program = do
        tx <- either (fail . show) pure (publishReferenceScript Nothing pricedParameters payer (Coin 40_000_000) (scriptOfProgram program))
        signed <- either (fail . show) pure (signWithPaymentKey paymentKeyEnvelope tx)
        pure (fromIntegral (signed ^. sizeTxF))

-- | The publications a signed size puts above the ceiling: the gate.
gateRefuses :: Integer -> [(String, Int)] -> [(String, Int)]
gateRefuses ceiling' sizes = [(name, size) | (name, size) <- sizes, toInteger size > ceiling']

-- ---------------------------------------------------------------------
-- The units a transaction declares, as the node sees them
-- ---------------------------------------------------------------------

-- | The units a transaction declares for each of its purposes.
declaredBy :: ConwayTx -> Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits
declaredBy tx = let Redeemers redeemers = tx ^. witsTxL . rdmrsTxWitsL in Map.map snd redeemers

{- | Whether the transaction declares, for every purpose, the units this node measures (1,000,000 memory and 400,000,000 steps)
with the margin of a tenth: the transaction a command built at the units it measured, which is what its settling evaluation sees.
-}
atMeasuredWithMargin :: ConwayTx -> Bool
atMeasuredWithMargin tx = not (Map.null declared) && all (== ExUnits 1_100_000 440_000_000) declared
  where
    declared = declaredBy tx

-- | What the node answers when the first purpose of the transaction needs one more memory than the transaction declares for it.
needsOneMore :: ConwayTx -> EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
needsOneMore tx = case Map.lookupMin (declaredBy tx) of
    Just (purpose, ExUnits memory steps) -> Map.insert purpose (Right (ExUnits (memory + 1) steps))
    Nothing -> id

{- | What the node answers when the transaction is one a command built at the units the node measured, whatever margin it was left, and
its first purpose needs one more memory than the transaction declares for it: the transaction is judged by what it declares, not by the
margin a transaction with room would have been given. A transaction that declares, for some purpose, less than the answer measures or
more than a tenth above it is not that transaction (the first evaluation of a command is of a transaction declared at placeholders).
-}
needsOneMoreThanDeclared :: ConwayTx -> EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
needsOneMoreThanDeclared tx answer
    | builtAtMeasured = needsOneMore tx answer
    | otherwise = answer
  where
    declared = declaredBy tx
    builtAtMeasured =
        not (Map.null declared)
            && Map.keys declared == Map.keys answer
            && and (Map.intersectionWith within declared answer)
    within (ExUnits memory steps) = \case
        Right (ExUnits measuredMemory measuredSteps) ->
            memory >= measuredMemory
                && steps >= measuredSteps
                && memory <= measuredMemory + (measuredMemory + 9) `div` 10
                && steps <= measuredSteps + (measuredSteps + 9) `div` 10
        Left _ -> False

-- | The memory a refusal states after a word: the number that stands before @memory@ after the first @needs@ or @declares@.
memoryStatedAfter :: String -> String -> Maybe Integer
memoryStatedAfter word text = case dropWhile (/= word) (words text) of
    _ : number : "memory" : _ | not (null number), all (`elem` ['0' .. '9']) number -> Just (read number)
    _ -> Nothing

-- | A purpose no transaction of these tests declares.
extraPurpose :: ConwayPlutusPurpose AsIx ConwayEra
extraPurpose = ConwayMinting (AsIx 99)

{- | What the node answers when the first purpose of the transaction is left unanswered, the second needs one more memory than the
transaction declares for it, and a purpose the transaction does not declare is answered for.
-}
missingOverAndExtra :: ConwayTx -> EvaluateTxResult ConwayEra -> EvaluateTxResult ConwayEra
missingOverAndExtra tx answer = case Map.toAscList (declaredBy tx) of
    (first, _) : (second, ExUnits memory steps) : _ ->
        Map.insert extraPurpose (Right (ExUnits 1 1)) (Map.insert second (Right (ExUnits (memory + 1) steps)) (Map.delete first answer))
    _ -> answer
