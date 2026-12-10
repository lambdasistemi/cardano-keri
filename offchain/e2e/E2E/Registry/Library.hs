{-# LANGUAGE DataKinds #-}
{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : E2E.Registry.Library
Description : The registry: genesis, booking, fold and return, through the library
-}
module E2E.Registry.Library (
    consumerParty,
    terminationFolderParty,
    expectedRequestLovelace,
    applicationAddress,
    simpleFee,
    foldFee,
    registryRoot,
    buildReturnTx,
    registryJourney,
    awaitChainTime,
    bookingMinted,
) where

import Cardano.KERI.AID.Application (ApplicationParameters (..), RegistrationData (..))
import Cardano.KERI.AID.Checkpoint.Datum (CheckpointDatum (..))
import Cardano.KERI.AID.Checkpoint.FreezeBond (Role (..))
import Cardano.KERI.AID.E2E.Datum (extractDatum)
import Cardano.KERI.AID.E2E.FoldGuard (FoldRefusal (..))
import Cardano.KERI.AID.E2E.RegistrationFold (registryProof, registryRootOf)
import Cardano.KERI.AID.E2E.Rejection (consumedInputAlone, refuseExpiryBeside)
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.Registry (RegistryTerms (..))
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex, tokenValue)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..))
import Cardano.KERI.Deployment.Registry.Transaction.Registration qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Return qualified as Tx
import Cardano.KERI.Deployment.Registry.Transaction.Types (ValidityPlan (..))
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.WalletHolding (requireNoneHeld)
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL)
import Cardano.Ledger.Coin (Coin (..), unCoin)
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (bodyTxL)
import Cardano.Ledger.Mary.Value (MultiAsset (..))
import Cardano.Ledger.Plutus.ExUnits (ExUnits (..))
import Cardano.Ledger.TxIn (TxIn (..))
import Cardano.Node.Client.E2E.Setup (addKeyWitness)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (LedgerSnapshot (..), Provider (..))
import Cardano.Node.Client.Submitter (SubmitResult (..), Submitter (..))
import Control.Concurrent (threadDelay)
import Control.Exception (try)
import Control.Monad (unless)
import Data.ByteString (ByteString)
import Data.ByteString.Char8 qualified as B8
import Data.List (find)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Data.Word (Word32)
import E2E.Checkpoint.Builders
import E2E.Checkpoint.Devnet
import E2E.Checkpoint.Scenarios
import Lens.Micro ((^.))
import Singular.State.Assemble (inlineDatumOf)
import Singular.State.Records (stateDatum)

consumerParty :: Party
consumerParty = Party consumerAddress consumerKey

terminationFolderParty :: Party
terminationFolderParty = Party terminationFolderAddress terminationFolderKey

{- | The lovelace the journeys expect a booked request to hold: the deposit they
commit, the registration cost and the minimum tip of the devnet's own terms.
It is not read from a builder.
-}
expectedRequestLovelace :: CheckpointEnv -> Integer
expectedRequestLovelace env =
    requestDeposit' env
        + registrationCost (registryParameters (envTerms env))
        + minimumTip (registryParameters (envTerms env))

applicationAddress :: CheckpointEnv -> Addr
applicationAddress = Tx.applicationAddress . deploymentOf

simpleFee :: Integer
simpleFee = 3_000_000

foldFee :: Integer
foldFee = 4_000_000

-- | The root of a registry holding exactly the given keys.
registryRoot :: [ByteString] -> ByteString
registryRoot registered = registryRootOf registered []

{- | The return of a booked request after its deadline: the refund address is
paid everything but the tip, and the returner keeps the tip.
-}
buildReturnTx ::
    CheckpointEnv ->
    Party ->
    Booking ->
    ValidityPlan ->
    Addr ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildReturnTx env party booking validity refundTo = buildReturnBurningTx env party booking validity refundTo []

{- | The same return, composed with the burn of the attestations the party holds in the given
outputs: the one transaction returns the request and retires what its booking attested.
-}
buildReturnBurningTx ::
    CheckpointEnv ->
    Party ->
    Booking ->
    ValidityPlan ->
    Addr ->
    [(TxIn, TxOut ConwayEra)] ->
    Map.Map (ConwayPlutusPurpose AsIx ConwayEra) ExUnits ->
    IO (ConwayTx, Set.Set (ConwayPlutusPurpose AsIx ConwayEra))
buildReturnBurningTx env party booking validity refundTo held budgets = do
    params <-
        withinSecs 30 "registration return: query parameters" $
            queryProtocolParams (envProvider env)
    payer <- payerOf env party
    references <- registryReferences env
    unwrapBuild
        ( Tx.returnRequestsBurning
            params
            (deploymentOf env)
            references
            payer
            booking
            validity
            refundTo
            held
            budgets
        )

-- | The spend purpose of a booked request in a transaction that spends it.
requestSpendPurpose ::
    Booking -> ConwayTx -> ConwayPlutusPurpose AsIx ConwayEra
requestSpendPurpose booking tx =
    ConwaySpending
        ( AsIx
            ( spendingIndex
                (fst (bookingOutput booking))
                (tx ^. bodyTxL . inputsTxBodyL)
            )
        )

{- | The journey of identities through the registry. The first books, a
different party folds, and the checkpoint stands at the validator's address
holding its deposit and the active token, with the registry's root moved. A
second identity books and is not folded: the same fold is accepted inside its
window and refused after the deadline, a return that pays another address is
refused, and the return to the refund address is accepted and pays everything
but the tip.
-}
registryJourney :: CheckpointEnv -> IO ()
registryJourney env = do
    (fixture, _) <- loadLifecycleFixture
    other <- rsRegistration <$> loadRotateStoryFixture
    references <- deployRegisterReferences env
    shortProof <- mintHashProof env (ownerParty env) fixture
    -- no domain term caps this body: the application refuses it for its lovelace, whatever the width
    shortValidity <- tipValidity env "booking one lovelace short"
    let shortRecord = registrationRecord env fixture shortValidity
    (shortTx, _) <- bookingTx env fixture shortProof shortRecord shortValidity (-1) Map.empty
    refusedAt env "booking one lovelace short" (ownerParty env) (ConwayMinting (AsIx (bookingApplicationIx env fixture shortRecord))) shortTx
    (checkpoint, _) <- productionRegisterScenarioUsingReferences env references fixture
    let (checkpointIn, checkpointOut) = checkpointUtxo checkpoint
        key = checkpointKey env fixture
    unless (holdsCheckpointToken env (checkpointDatum checkpoint) checkpointOut) $
        fail "the delivered checkpoint does not hold the active token of its AID"
    unless (checkpointOut ^. addrTxOutL == roleAddress env Active) $
        fail "the delivered checkpoint is not at the checkpoint validator's address"
    unless (unCoin (checkpointOut ^. coinTxOutL) == requestDeposit' env) $
        fail "the delivered checkpoint does not hold the committed deposit"
    unless (extractDatum checkpointOut == Just (V2 (checkpointFacts checkpoint))) $
        fail "the delivered checkpoint does not carry the initial datum of the request"
    (_, stateAfter) <- currentState env
    unless (inlineDatumOf stateAfter == Just (stateDatum (snd (registryProof [] [] key)))) $
        fail "the registry's root is not the root of the one registered key"
    dbg ("delivered checkpoint " <> show checkpointIn)
    -- a second identity, booked and left unfolded
    second <- bookRegistration env other
    let foldOf validity =
            buildFoldTx
                env
                FoldRequest
                    { foldBooking = second
                    , foldRegistered = [key]
                    , foldTerminated = []
                    , foldState = Nothing
                    , foldValidity = validity
                    , foldParty = folderParty
                    }
                Map.empty
        deadline = requestProcessDeadline (bookingRecord second)
    -- a positive application evaluation: planned like the fold of the main journey, wide and ending no later than its booking's process deadline
    (inWindow, _) <- wideValidity env (Just deadline) "second fold inside its window"
    (controlTx, controlPurposes) <- foldOf inWindow
    controlObserved <-
        withinSecs 120 "second fold inside its window: evaluate" $
            evaluateTx (envProvider env) (addKeyWitness (partyKey folderParty) controlTx)
    _ <- requireExactAllRight "second fold inside its window" controlPurposes controlObserved
    awaitChainTime env "second request deadline" deadline
    -- the late-fold control: the process deadline is the term, and the interval starts at or after it (awaitChainTime above), so it ends after it whatever its width
    late <- tipValidity env "second fold after its deadline"
    (lateTx, _) <- foldOf late
    refusedAt env "fold after the deadline" folderParty (requestSpendPurpose second lateTx) lateTx
    -- a return: its term is a lower bound at or after the process deadline and a nonempty interval (application/clock.ak), which does not cap the width
    returnValidity <- tipValidity env "registration return"
    unless (lowerPosixMs returnValidity >= deadline) $
        fail "the return interval does not start at the deadline"
    (strayTx, _) <-
        buildReturnTx env folderParty second returnValidity folderAddress Map.empty
    refusedAt
        env
        "return paying another address"
        folderParty
        (requestSpendPurpose second strayTx)
        strayTx
    -- the controller returns its own request after the deadline and, in the same transaction, burns the
    -- attestation its booking left in its change: the return composed with the burn
    attestationHeld <- heldAttestation env (ownerParty env) second
    returnTxId <- retryExpired "registration return composed with the burn of its attestation" $ do
        -- the interval is planned here, after the controls above, as late as the build allows
        -- a return: the same lower-bound term, no cap on the width
        burnValidity <- tipValidity env "registration return, with the burn"
        unless (lowerPosixMs burnValidity >= deadline) $
            fail "the return interval does not start at the deadline"
        submitTwoPassBy
            (ownerParty env)
            env
            "registration return composed with the burn of its attestation"
            (buildReturnBurningTx env (ownerParty env) second burnValidity (envOwner env) [attestationHeld])
    refunded <-
        pollOutput
            (envProvider env)
            returnTxId
            [0]
            ( \out ->
                out ^. addrTxOutL == envOwner env
                    && unCoin (out ^. coinTxOutL)
                        == expectedRequestLovelace env - minimumTip (registryParameters (envTerms env))
            )
    unless (isJust refunded) $
        fail "the return did not pay the refund address everything but the tip"
    -- the node is asked, and answers, and the wallet holds none of the attestation: a failed query fails the journey
    requireNoneHeld
        "the attestation of the returned booking, after its burn"
        ( fmap (map snd) $
            withinSecs 30 "query the wallet after the return" $
                queryUTxOs (envProvider env) (partyAddr (ownerParty env))
        )
        (Tx.attestationPolicyId (deploymentOf env))
        (Tx.attestationName (deploymentOf env) 0 (bookingRecord second))
    duplicateRegistrationJourney env (checkpointUtxo checkpoint) key other

{- | A second registration of a registered AID cannot be folded. A new identity
is booked twice and the registry, which holds one key, is the state both folds
are built against. The second fold is accepted by the scripts when built; the
first is submitted and lands, delivering the booking's initial state although
the fold came later; the second, submitted after that, is refused by the ledger
because the registry state output it spends is consumed; and a fold of the same
booking built afterwards is refused by the builder. No refusal touches a
checkpoint or the registry's root.
-}
duplicateRegistrationJourney ::
    CheckpointEnv ->
    (TxIn, TxOut ConwayEra) ->
    ByteString ->
    InceptionExport ->
    IO ()
duplicateRegistrationJourney env (heldIn, heldOut) heldKey fixture = do
    let newKey = checkpointKey env fixture
        secondParty = ownerParty env
        planFor booking party registered state validity =
            FoldRequest
                { foldBooking = booking
                , foldRegistered = registered
                , foldTerminated = []
                , foldState = state
                , foldValidity = validity
                , foldParty = party
                }
    firstBooking <- bookRegistration env fixture
    secondBooking <- bookRegistration env fixture
    preFold <- currentState env
    let secondPlan = planFor secondBooking secondParty
        secondFold registered state validity = buildFoldTx env (secondPlan registered state validity)
    -- the second fold, built against the registry as it stands, is accepted by the scripts
    (built, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, built before the first lands"
    (beforeTx, beforePurposes) <- secondFold [heldKey] (Just preFold) built Map.empty
    beforeObserved <-
        withinSecs 120 "second fold, built before the first lands: evaluate" $
            evaluateTx (envProvider env) (addKeyWitness (partyKey secondParty) beforeTx)
    beforeUnits <-
        requireExactAllRight "second fold, built before the first lands" beforePurposes beforeObserved
    -- the first fold comes strictly after its booking: the chain must have passed the booking's upper bound before the fold is planned
    awaitTipPast env "first fold" (upperSlot (bookingValidity firstBooking))
    -- the first fold, for a new key, lands
    (firstTxId, firstValidity) <- retryExpired "first fold" $ do
        (validity, plannedAt) <- wideValidity env (Just (requestProcessDeadline (bookingRecord firstBooking))) "first fold"
        txId <-
            submissionId
                <$> submitTwoPassPlanned
                    (Just plannedAt)
                    folderParty
                    env
                    "first fold"
                    (buildFoldTx env (planFor firstBooking folderParty [heldKey] Nothing validity))
        pure (txId, validity)
    (deliveredIn, deliveredOut) <-
        pollOutput (envProvider env) firstTxId [0] (holdsRegistrationToken env fixture)
            >>= requireJust "the delivered checkpoint of the first fold did not settle"
    dbg ("registration fold transaction " <> show firstTxId <> " (new key)")
    unless (extractDatum deliveredOut == Just (V2 (registeredFacts env fixture (bookingValidity firstBooking)))) $
        fail "the delivered checkpoint does not carry the booking's initial state"
    unless (upperPosixMs (bookingValidity firstBooking) < lowerPosixMs firstValidity) $
        fail "the first fold did not come after its booking"
    (_, stateAfter) <- currentState env
    let rootAfter = stateDatum (registryRoot [heldKey, newKey])
        unchangedAfter what = do
            -- both checkpoints and the registry's root are as the first fold left them
            held <-
                withinSecs 30 "query the checkpoints" $
                    queryUTxOByTxIn (envProvider env) (Set.fromList [heldIn, deliveredIn])
            unless
                ( Map.lookup heldIn held == Just heldOut
                    && Map.lookup deliveredIn held == Just deliveredOut
                )
                $ fail ("a checkpoint changed after " <> what)
            (_, stateNow) <- currentState env
            unless (inlineDatumOf stateNow == Just rootAfter) $
                fail ("the registry's root changed after " <> what)
    unless (inlineDatumOf stateAfter == Just rootAfter) $
        fail "the registry's root is not the root of its two keys"
    -- the second fold, built against the state the first consumed, is refused by the ledger
    retryExpired "second fold against a consumed state" $ do
        -- a fold: capped by its booking's process deadline
        (retry, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, submitted after the first landed"
        (retryTx, _) <-
            secondFold [heldKey] (Just preFold) retry (Map.map deterministicMargin beforeUnits)
        refused <-
            withinSecs 60 "submit the second fold" $
                submitTx (envSubmitter env) (addKeyWitness (partyKey secondParty) retryTx)
        case refused of
            Submitted _ -> fail "the ledger accepted a second fold against a consumed registry state"
            Rejected reason -> do
                refuseExpiryBeside (consumedInputAlone (show (fst preFold)) (fromIntegral (spendingIndex (fst preFold) (retryTx ^. bodyTxL . inputsTxBodyL)))) "the second fold" reason
                dbg ("second fold refused: " <> oneLine (B8.unpack reason))
                unless
                    ( consumedInputAlone
                        (show (fst preFold))
                        (fromIntegral (spendingIndex (fst preFold) (retryTx ^. bodyTxL . inputsTxBodyL)))
                        (B8.unpack reason)
                    )
                    $ fail "the second fold was refused, but not for the consumed registry state alone"
    unchangedAfter "the ledger's refusal of the second fold"
    -- the second fold built honestly now is refused by the builder
    -- a fold: capped by its booking's process deadline
    (now, _) <- wideValidity env (Just (requestProcessDeadline (bookingRecord secondBooking))) "second fold, built after the first landed"
    asBuilt <- try (secondFold [heldKey, newKey] Nothing now Map.empty)
    case asBuilt of
        Left (KeyAlreadyRegistered refusedKey)
            | refusedKey == newKey -> pure ()
        Left refusal -> fail ("the builder refused for another reason: " <> show refusal)
        Right _ -> fail "the builder built a fold for a registered key"
    unchangedAfter "the builder's refusal of a registered key"
    staleList <- try (secondFold [heldKey] Nothing now Map.empty)
    case staleList of
        Left KeysAreNotTheRegistry -> pure ()
        Left refusal -> fail ("the builder refused for another reason: " <> show refusal)
        Right _ -> fail "the builder trusted keys that are not the registry"
    unchangedAfter "the builder's refusal of keys that are not the registry"

{- | Wait until the start of the ledger tip's slot is at or after an instant,
which may be farther away than the node's forecast reaches.
-}
awaitChainTime :: CheckpointEnv -> String -> Integer -> IO ()
awaitChainTime env label instant = go (pollAttempts * 8)
  where
    go remaining
        | remaining <= 0 = fail (label <> ": the chain did not reach " <> show instant)
        | otherwise = do
            snapshot <-
                withinSecs 30 (label <> ": query the tip") $
                    queryLedgerSnapshot (envProvider env)
            now <- slotStartPosixMs env (ledgerTipSlot snapshot)
            if now >= instant
                then pure ()
                else threadDelay 1_000_000 >> go (remaining - 1 :: Int)

{- | The index of the application's minting purpose in a booking of a request: the
application, the attestation and the hash-proof policies all mint, in the order of
their policy identifiers.
-}
bookingApplicationIx :: CheckpointEnv -> InceptionExport -> RegistrationData -> Word32
bookingApplicationIx env fixture record =
    mintingIndex (applicationPolicy env) (bookingMinted env [(fixture, record)])

{- | What the booking of requests mints, the requests in the order of their output positions: each
approval and attestation once, and each proof burned.
-}
bookingMinted :: CheckpointEnv -> [(InceptionExport, RegistrationData)] -> MultiAsset
bookingMinted env requests =
    mconcat
        [ tokenValue (applicationPolicy env) (Tx.approval record) 1
            <> tokenValue (Tx.attestationPolicyId (deploymentOf env)) (Tx.attestationName (deploymentOf env) position record) 1
            <> tokenValue (envHashProofPolicy env) (Tx.inceptionProofName fixture) (-1)
        | (position, (fixture, record)) <- zip [0 ..] requests
        ]

{- | The output of a party's wallet that holds the attestation of a request booked alone: the
attestation named for its first output.
-}
heldAttestation :: CheckpointEnv -> Party -> Booking -> IO (TxIn, TxOut ConwayEra)
heldAttestation env party booking = do
    outputs <-
        withinSecs 30 "query the wallet for the attestation" $
            queryUTxOs (envProvider env) (partyAddr party)
    requireJust
        "no output of the wallet holds the attestation of the booking"
        ( find
            ( hasAsset
                (Tx.attestationPolicyId (deploymentOf env))
                (Tx.attestationName (deploymentOf env) 0 (bookingRecord booking))
                . snd
            )
            outputs
        )
