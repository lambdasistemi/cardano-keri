{-# LANGUAGE DataKinds #-}
{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryBookingEvaluationSpec
Description : The booking and the burn the builders write, evaluated by the ledger

"Cardano.KERI.Deployment.RegistryBookingShapeSpec" reads the transactions the
builders write. These examples hand the same transactions to the ledger's own
script evaluator ('evalTxExUnits'), under the protocol parameters and cost
models recorded from the preprod node, over the registry's real applied
programs ('registryScriptsOf') published as reference scripts, the
configuration record the genesis builder writes and the hash proofs the premint
builder writes. Nothing here writes a script context: the ledger translates the
transaction.

Each accepted transaction stands beside refused neighbours that differ from it
by one thing, each applied to the transaction the builder wrote:

* an attestation of another name, a second attestation, a quantity of two;
* a hash proof not burned exactly;
* two requests that have changed places;
* the evidence of one key given for the other.
-}
module Cardano.KERI.Deployment.RegistryBookingEvaluationSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application (Action (..), actionData)
import Cardano.KERI.AID.Checkpoint.Wire (bookingAttestationIssueData)
import Cardano.KERI.Deployment.KEL (InceptionExport (..))
import Cardano.KERI.Deployment.LedgerEvaluation (
    Judgement (..),
    Purpose (..),
    acceptedAt,
    accepts,
    evaluated,
    judge,
    mintOf,
    negative,
    onPolicy,
    parameters,
    purposeOf,
    refusedAt,
    setUpFailureAt,
    withMint,
 )
import Cardano.KERI.Deployment.RefusalAt (Verdict (..), evaluationRefusedAt, renderEvaluationFailure, requireRefusedAt, verdictAt)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), registryInitialFloor, registryMinimumDeposit)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (mintingIndex)
import Cardano.KERI.Deployment.Registry.Transaction.Registration (Booking (..), deliveredHolding)
import Cardano.KERI.Deployment.Registry.Transaction.Return (burnAttestations, returnRequests, returnRequestsBurning)
import Cardano.KERI.Deployment.Registry.Transaction.Types (Payer (..), RegistryDeployment (..), RegistryReferences (..), ValidityPlan (..), applicationPolicyId, attestationPolicyId, statePolicyId)
import Cardano.KERI.Deployment.RegistryBookingShapeSpec (
    Scenario (..),
    applicationBytes,
    claimsOf,
    double,
    firstRecord,
    foldChain,
    foldOf,
    genesisOf,
    publish,
    redeemerOf,
    scenarioWith,
    single,
 )
import Cardano.KERI.Deployment.RegistryTransactionsSpec (
    afterTx,
    built,
    interval,
    outputAt,
    pricedParameters,
    producedBy,
    terms,
    walletOf,
 )
import Cardano.KERI.Deployment.Script (Observers (..), ScriptArtifact (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxWits (Redeemers (..))
import Cardano.Ledger.Api.Scripts.Data (Data (..), Datum (..), binaryDataToData)
import Cardano.Ledger.Api.Tx (bodyTxL, witsTxL)
import Cardano.Ledger.Api.Tx.Body (inputsTxBodyL, outputsTxBodyL, referenceInputsTxBodyL, treasuryDonationTxBodyL, vldtTxBodyL)
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL)
import Cardano.Ledger.BaseTypes (TxIx (..))
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Hashes (unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Slotting.Slot (SlotNo (..))
import Data.ByteString qualified as BS
import Data.ByteString.Short qualified as SBS
import Data.Foldable (toList)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Data.Sequence.Strict qualified as StrictSeq
import Data.Set qualified as Set
import Data.Word (Word32)
import Lens.Micro ((%~), (&), (.~), (^.))
import PlutusCore.Data qualified as PLC
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Test.Hspec (Spec, anyIOException, describe, it, shouldBe, shouldNotBe, shouldSatisfy, shouldThrow)

-- | What the ledger resolves the transaction's inputs and references against.
chainOf :: Scenario -> Map TxIn (TxOut ConwayEra)
chainOf s =
    Map.fromList $
        scKnown s
            <> [ referenceApplication references
               , referenceConfiguration references
               , referenceAttestation references
               , referenceHashProof references
               , referenceState references
               , scState s
               ]
  where
    references = scReferences s

-- | The refund address of a request datum, made an address no checkpoint can record: a pointer stake part.
pointerRefund :: PLC.Data -> PLC.Data
pointerRefund = \case
    PLC.Constr 1 [PLC.Constr 0 fields]
        | (before, PLC.Constr 0 [payment, _] : after) <- splitAt 3 fields ->
            PLC.Constr 1 [PLC.Constr 0 (before <> [PLC.Constr 0 [payment, PLC.Constr 0 [PLC.Constr 1 [PLC.I 1, PLC.I 2, PLC.I 3]]]] <> after)]
    other -> other

spec :: Spec
spec = describe "#559 the booking transaction, evaluated by the ledger" $ do
    describe "one request" $ do
        it "is accepted by the application's mint, the attestation policy and the hash proof policy" $ do
            params <- parameters
            s <- scenarioWith publish single
            let answers = evaluated params (chainOf s) (scBooking s)
            Map.size answers `shouldBe` 3
            answers `shouldSatisfy` accepts
        it "is refused by the attestation policy and the application when the attestation it mints is named for another claim" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
                policy = attestationPolicyId registry
                flipName (AssetName name) = AssetName (SBS.pack (map (+ 1) (SBS.unpack name)))
            negative
                params
                (chainOf s)
                (scBooking s)
                (withMint (onPolicy policy (Map.mapKeys flipName)))
                mintOf
                [Minting policy, Minting (applicationPolicyId registry)]
                [Minting (hashProofPolicyOf registry)]
        it "is refused by the attestation policy and the application when it mints two units of its attestation" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
                policy = attestationPolicyId registry
            negative
                params
                (chainOf s)
                (scBooking s)
                (withMint (onPolicy policy (Map.map (* 2))))
                mintOf
                [Minting policy, Minting (applicationPolicyId registry)]
                [Minting (hashProofPolicyOf registry)]
        it "is refused by the attestation policy alone when it mints an attestation nobody verified besides its own" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
                policy = attestationPolicyId registry
            negative
                params
                (chainOf s)
                (scBooking s)
                (withMint (onPolicy policy (Map.insert (AssetName "an attestation nobody verified") 1)))
                mintOf
                [Minting policy]
                [Minting (applicationPolicyId registry), Minting (hashProofPolicyOf registry)]
        it "is refused by the attestation policy when its hash proof is not burned exactly" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
            negative
                params
                (chainOf s)
                (scBooking s)
                (withMint (onPolicy (hashProofPolicyOf registry) (Map.map (* 2))))
                mintOf
                [Minting (attestationPolicyId registry)]
                [Minting (applicationPolicyId registry)]

    describe "the booking guards a deposit and a refund address must meet" $ do
        it "is accepted with a deposit that leaves the pool one premium, and refused at the application with one lovelace less" $ do
            params <- parameters
            let initialFloor = registryInitialFloor terms
                book amount = scenarioWith publish [("kli-export-single.cesr", amount)]
            atFloor <- book initialFloor
            short <- book (initialFloor - 1)
            evaluated params (chainOf atFloor) (scBooking atFloor) `shouldSatisfy` accepts
            let answers = evaluated params (chainOf short) (scBooking short)
                registry = scRegistry short
            -- the deposit is what differs
            map (\(_, _, committed) -> committed) (claimsOf registry (scBooking short) (scRecords short))
                `shouldBe` [initialFloor - 1]
            refusedAt (scBooking short) answers (Minting (applicationPolicyId registry)) `shouldBe` True
            acceptedAt (scBooking short) answers (Minting (attestationPolicyId registry)) `shouldBe` True
        it "is refused at the application when its deposit is one lovelace below the registry's minimum" $ do
            params <- parameters
            atFloor <- scenarioWith publish [("kli-export-single.cesr", registryInitialFloor terms)]
            below <- scenarioWith publish [("kli-export-single.cesr", registryMinimumDeposit terms - 1)]
            -- the positive neighbour: the same booking at the floor is accepted
            evaluated params (chainOf atFloor) (scBooking atFloor) `shouldSatisfy` accepts
            let answers = evaluated params (chainOf below) (scBooking below)
            refusedAt (scBooking below) answers (Minting (applicationPolicyId (scRegistry below))) `shouldBe` True
        it "is refused at the application alone when the refund address of the request is one no checkpoint can record" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
            negative
                params
                (chainOf s)
                (scBooking s)
                (\tx -> tx & bodyTxL . outputsTxBodyL %~ onFirst (datumTxOutL %~ retargetDatum pointerRefund))
                (\tx -> map datumOfOutput (toList (tx ^. bodyTxL . outputsTxBodyL)))
                [Minting (applicationPolicyId registry)]
                [Minting (attestationPolicyId registry), Minting (hashProofPolicyOf registry)]

    describe "two requests of other identities and deposits" $ do
        it "is accepted, each attestation named for its own output position" $ do
            params <- parameters
            s <- scenarioWith publish double
            let answers = evaluated params (chainOf s) (scBooking s)
            Map.size answers `shouldBe` 3
            answers `shouldSatisfy` accepts
            map (\(p, _, _) -> p) (claimsOf (scRegistry s) (scBooking s) (scRecords s)) `shouldBe` [0, 1]
        it "is refused by the attestation policy and the application when the two requests have changed places" $ do
            params <- parameters
            s <- scenarioWith publish double
            let registry = scRegistry s
            negative
                params
                (chainOf s)
                (scBooking s)
                (\tx -> tx & bodyTxL . outputsTxBodyL %~ swapFirstTwo)
                (\tx -> map datumOfOutput (toList (tx ^. bodyTxL . outputsTxBodyL)))
                [Minting (attestationPolicyId registry), Minting (applicationPolicyId registry)]
                [Minting (hashProofPolicyOf registry)]
        it "is refused by the attestation policy alone when the evidence of one key is given for the other" $ do
            params <- parameters
            s <- scenarioWith publish double
            let registry = scRegistry s
                policy = attestationPolicyId registry
                position = mintingIndex policy (mintOf (scBooking s))
                swapped =
                    case scExports s of
                        [first', second'] ->
                            bookingAttestationIssueData
                                (applicationBytes registry)
                                [(0, inceptionEvidence second'), (1, inceptionEvidence first')]
                        _ -> error "two exports were built"
            negative
                params
                (chainOf s)
                (scBooking s)
                (\tx -> tx & witsTxL . rdmrsTxWitsL %~ replaceRedeemer position swapped)
                (`redeemerOf` policy)
                [Minting policy]
                [Minting (applicationPolicyId registry)]
        it "is refused by the application and the attestation policy when one of its two attestations is missing" $ do
            params <- parameters
            s <- scenarioWith publish double
            let registry = scRegistry s
                policy = attestationPolicyId registry
            negative
                params
                (chainOf s)
                (scBooking s)
                (withMint (onPolicy policy (Map.take 1)))
                mintOf
                [Minting policy, Minting (applicationPolicyId registry)]
                [Minting (hashProofPolicyOf registry)]

    describe "the fold of a booked request, with no evidence, no proof and no withdrawal" $ do
        -- one wallet books and folds here: the evaluator fixture; the distinct folder and the settled spends belong to the node journey
        it "is accepted by the application's spend and mint and by the state script's spend and mint" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            let answers = evaluated params (foldChain s) tx
            Map.size answers `shouldBe` 4
            answers `shouldSatisfy` accepts
        it "is refused at the application when the holding it pays holds one lovelace more" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            foldNegative params s tx (bodyTxL . outputsTxBodyL %~ onHolding s (coinTxOutL %~ (<> Coin 1))) outputsOfTx
        it "is refused at the application when the holding carries another datum" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            foldNegative params s tx (bodyTxL . outputsTxBodyL %~ onHolding s (datumTxOutL .~ mkInlineDatum (PLC.B "another datum"))) outputsOfTx
        it "is refused at the application when it donates nothing to the treasury" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            foldNegative params s tx (bodyTxL . treasuryDonationTxBodyL .~ Coin 0) (\t -> t ^. bodyTxL . treasuryDonationTxBodyL)
        it "is refused by the state script when it also spends the registry's locator (fold-refuses-locator)" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            (genesisTx, _, _) <- genesisOf (scRegistry s) (walletOf 0x10)
            let (locatorRef, locatorOut) = outputAt genesisTx 1
                stateRef = fst (scState s)
                chain = Map.insert locatorRef locatorOut (foldChain s)
                tampered = withExtraSpend locatorRef stateRef tx
                answers = evaluated params chain tampered
            -- the control: the same fold without the locator is accepted, and the locator is an output of the registry's own genesis
            evaluated params (foldChain s) tx `shouldSatisfy` accepts
            Set.member locatorRef (tampered ^. bodyTxL . inputsTxBodyL) `shouldBe` True
            Set.member locatorRef (tx ^. bodyTxL . inputsTxBodyL) `shouldBe` False
            -- a state script ran and refused: at the state output the fold decides, at the locator it also spends, or at both
            refusedAt tampered answers (SpendingOf stateRef) || refusedAt tampered answers (SpendingOf locatorRef) `shouldBe` True
            -- the application's spend of the request is not where the fold is refused
            acceptedAt tampered answers (SpendingOf (fst (outputAt (scBooking s) 0))) `shouldBe` True
        it "is refused by the application's spend of the request when the fold also spends the configuration record (configuration-record-unspendable: the explicit branch, whatever the record's own purpose says)" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            (genesisTx, _, _) <- genesisOf (scRegistry s) (walletOf 0x10)
            let (_, configurationOut) = outputAt genesisTx 2
                -- a record of the registry as a further output the fold spends: the record of the registry the fold reads by reference stays a reference only
                configurationRef = TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "32 bytes") (hashFromBytes (BS.replicate 32 0x5d))))) (TxIx 0)
                request = fst (outputAt (scBooking s) 0)
                chain = Map.insert configurationRef configurationOut (foldChain s)
                tampered = withExtraSpend configurationRef request tx
                answers = evaluated params chain tampered
            -- the control: the same fold without the record is accepted, and the record is an output of the registry's own genesis
            evaluated params (foldChain s) tx `shouldSatisfy` accepts
            Set.member configurationRef (tampered ^. bodyTxL . inputsTxBodyL) `shouldBe` True
            Set.member configurationRef (tx ^. bodyTxL . inputsTxBodyL) `shouldBe` False
            -- the request's own spend is refused for the record the fold also spends, and this is not the record's own refusal
            refusedAt tampered answers (SpendingOf request) `shouldBe` True
        it "is refused at the application when the configuration record is not read" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            let record = fst (referenceConfiguration (scReferences s))
            foldNegative params s tx (bodyTxL . referenceInputsTxBodyL %~ Set.delete record) (\t -> t ^. bodyTxL . referenceInputsTxBodyL)

    describe "the controller's burn of the attestations of two bookings" $ do
        it "is accepted by the attestation policy with no evidence at all" $ do
            params <- parameters
            (s, burn, utxo) <- burning
            Map.size (evaluated params utxo burn) `shouldBe` 1
            evaluated params utxo burn `shouldSatisfy` accepts
            Set.size (burn ^. bodyTxL . inputsTxBodyL) `shouldSatisfy` (>= 1)
            scRegistry s `seq` pure ()
        it "is refused by the attestation policy when it also mints an attestation" $ do
            params <- parameters
            (s, burn, utxo) <- burning
            let policy = attestationPolicyId (scRegistry s)
            negative
                params
                utxo
                burn
                (withMint (onPolicy policy (Map.insert (AssetName "a name nobody verified") 1)))
                mintOf
                [Minting policy]
                []
    describe "the return of a booked request after its deadline" $ do
        it "is accepted by the application's spend of the request and its mint of the burn of the approval" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- returnOf s returnValidity
            let answers = evaluated params (returnChain s) tx
            Map.size answers `shouldBe` 2
            answers `shouldSatisfy` accepts
        it "is accepted when it also burns the attestation its booking left in change, by the application and the attestation policy" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- returnBurningOf s returnValidity
            let answers = evaluated params (foldChain s) tx
            Map.size answers `shouldBe` 3
            answers `shouldSatisfy` accepts
        it "is refused by the application's spend when the refund goes to another address" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- returnOf s returnValidity
            returnNegative params s tx (bodyTxL . outputsTxBodyL %~ onFirst (addrTxOutL .~ payerAddress (walletOf 0x11))) outputsOfTx
        it "is refused by the application's spend when the refund is one lovelace short" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- returnOf s returnValidity
            returnNegative params s tx (bodyTxL . outputsTxBodyL %~ onFirst (coinTxOutL %~ (\(Coin c) -> Coin (c - 1)))) outputsOfTx
        it "is refused by the application's spend when the interval starts before the deadline" $ do
            params <- parameters
            s <- scenarioWith publish single
            early <- returnOf s (returnValidity{lowerSlot = SlotNo 1_030, lowerPosixMs = upperPosixMs interval + 5_000})
            tx <- returnOf s returnValidity
            returnNegative params s tx (const early) (\t -> t ^. bodyTxL . vldtTxBodyL)
    describe "a refusal counts only when the intended script ran and failed" $ do
        -- one representative control per kind of refusal in this slice: the mint of the booking, the guards of
        -- the deposit and the refund, the application's spend of a fold, the burn. A transaction that fails in
        -- its set-up, or at another purpose, must not satisfy the predicate the negatives above rely on.
        it "a mint refusal: the missing attestation script is a set-up failure, and the proof policy is not where the edit is refused" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
                policy = attestationPolicyId registry
                flipName (AssetName name) = AssetName (SBS.pack (map (+ 1) (SBS.unpack name)))
                edit = withMint (onPolicy policy (Map.mapKeys flipName))
                tampered = edit (scBooking s)
                real = evaluated params (chainOf s) tampered
                setUp = evaluated params (Map.delete (fst (referenceAttestation (scReferences s))) (chainOf s)) tampered
            -- the real refusal is an executed script's
            refusedAt tampered real (Minting policy) `shouldBe` True
            -- without the script the ledger cannot run it: a failure, not the policy's refusal
            setUpFailureAt tampered setUp (Minting policy) `shouldBe` True
            refusedAt tampered setUp (Minting policy) `shouldBe` False
            -- another purpose is not where the edit is refused
            refusedAsMeant (judge params (chainOf s) (scBooking s) edit mintOf [Minting (hashProofPolicyOf registry)] [])
                `shouldBe` False
        it "a guard refusal: the missing application script is a set-up failure, and the attestation policy is not where the pool is refused" $ do
            params <- parameters
            short <- scenarioWith publish [("kli-export-single.cesr", registryInitialFloor terms - 1)]
            let registry = scRegistry short
                tx = scBooking short
                real = evaluated params (chainOf short) tx
                setUp = evaluated params (Map.delete (fst (referenceApplication (scReferences short))) (chainOf short)) tx
            refusedAt tx real (Minting (applicationPolicyId registry)) `shouldBe` True
            setUpFailureAt tx setUp (Minting (applicationPolicyId registry)) `shouldBe` True
            refusedAt tx setUp (Minting (applicationPolicyId registry)) `shouldBe` False
            refusedAt tx real (Minting (attestationPolicyId registry)) `shouldBe` False
        it "a spend refusal: the missing application script is a set-up failure, and the state script is not where a fold is refused" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            let registry = scRegistry s
                request = fst (outputAt (scBooking s) 0)
                tampered = tx & bodyTxL . treasuryDonationTxBodyL .~ Coin 0
                real = evaluated params (foldChain s) tampered
                setUp = evaluated params (Map.delete (fst (referenceApplication (scReferences s))) (foldChain s)) tampered
            refusedAt tampered real (SpendingOf request) `shouldBe` True
            setUpFailureAt tampered setUp (SpendingOf request) `shouldBe` True
            refusedAt tampered setUp (SpendingOf request) `shouldBe` False
            refusedAt tampered real (Minting (statePolicyId registry)) `shouldBe` False
        it "a fold refusal at the application's mint alone does not satisfy a refusal at the request spend" $ do
            params <- parameters
            s <- scenarioWith publish single
            tx <- foldOf s
            let registry = scRegistry s
                request = fst (outputAt (scBooking s) 0)
                application = applicationPolicyId registry
                -- the application's mint is told to book: it judges that, and the spend reads no other script's redeemer
                position = mintingIndex application (mintOf tx)
                tampered = tx & witsTxL . rdmrsTxWitsL %~ replaceRedeemer position (PLC.List [actionData (BookRegistration 0)])
                answers = evaluated params (foldChain s) tampered
            evaluated params (foldChain s) tx `shouldSatisfy` accepts
            redeemerOf tampered application `shouldNotBe` redeemerOf tx application
            refusedAt tx answers (Minting application) `shouldBe` True
            refusedAt tx answers (SpendingOf request) `shouldBe` False
            -- what the earlier assertion (either purpose) would have accepted
            (refusedAt tx answers (SpendingOf request) || refusedAt tx answers (Minting application)) `shouldBe` True

        it "a burn refusal: the missing attestation script is a set-up failure, not the policy's refusal" $ do
            params <- parameters
            (s, burn, utxo) <- burning
            let policy = attestationPolicyId (scRegistry s)
                tampered = withMint (onPolicy policy (Map.insert (AssetName "a name nobody verified") 1)) burn
                real = evaluated params utxo tampered
                setUp = evaluated params (Map.delete (fst (referenceAttestation (scReferences s))) utxo) tampered
            refusedAt tampered real (Minting policy) `shouldBe` True
            setUpFailureAt tampered setUp (Minting policy) `shouldBe` True
            refusedAt tampered setUp (Minting policy) `shouldBe` False
    describe "the refusal assertions of the devnet journeys count only an executed script's failure at the intended purpose" $ do
        it "the verdict is an executed failure for the script that ran, and not for a set-up failure, an acceptance or an uncovered purpose" $ do
            params <- parameters
            short <- scenarioWith publish [("kli-export-single.cesr", registryInitialFloor terms - 1)]
            let registry = scRegistry short
                tx = scBooking short
                real = evaluated params (chainOf short) tx
                setUp = evaluated params (Map.delete (fst (referenceApplication (scReferences short))) (chainOf short)) tx
                intended = purposeOf tx (Minting (applicationPolicyId registry))
                other = purposeOf tx (Minting (attestationPolicyId registry))
                uncovered = ConwayMinting (AsIx 9)
            verdictAt real intended `shouldBe` ExecutedFailure
            -- without the application script the ledger cannot run it: a set-up failure at the very purpose
            verdictAt setUp intended `shouldBe` NotExecuted
            -- the attestation policy accepts this booking: an executed failure elsewhere is not an acceptance here
            verdictAt real other `shouldBe` Accepted
            verdictAt real uncovered `shouldBe` NotCovered
            requireRefusedAt "the control" real intended
            requireRefusedAt "the control" setUp intended `shouldThrow` anyIOException
            requireRefusedAt "the control" real other `shouldThrow` anyIOException
            requireRefusedAt "the control" real uncovered `shouldThrow` anyIOException
        it "an executed failure at another purpose does not satisfy the assertion for the intended one" $ do
            params <- parameters
            s <- scenarioWith publish single
            let registry = scRegistry s
                policy = attestationPolicyId registry
                flipName (AssetName name) = AssetName (SBS.pack (map (+ 1) (SBS.unpack name)))
                tampered = withMint (onPolicy policy (Map.mapKeys flipName)) (scBooking s)
                real = evaluated params (chainOf s) tampered
                attestation = purposeOf tampered (Minting policy)
                proof = purposeOf tampered (Minting (hashProofPolicyOf registry))
            verdictAt real attestation `shouldBe` ExecutedFailure
            -- the proof policy is satisfied by this edit: refused at the attestation, accepted at the proof
            verdictAt real proof `shouldBe` Accepted
            requireRefusedAt "the control" real attestation
            requireRefusedAt "the control" real proof `shouldThrow` anyIOException
        it "the installed command's report counts only the executed failure at the booking application's own purpose" $ do
            params <- parameters
            short <- scenarioWith publish [("kli-export-single.cesr", registryInitialFloor terms - 1)]
            s <- scenarioWith publish single
            let registry = scRegistry short
                tx = scBooking short
                application = purposeOf tx (Minting (applicationPolicyId registry))
                real = evaluated params (chainOf short) tx
                setUp = evaluated params (Map.delete (fst (referenceApplication (scReferences short))) (chainOf short)) tx
                policy = attestationPolicyId (scRegistry s)
                flipName (AssetName name) = AssetName (SBS.pack (map (+ 1) (SBS.unpack name)))
                tampered = withMint (onPolicy policy (Map.mapKeys flipName)) (scBooking s)
                elsewhere = evaluated params (chainOf s) tampered
                attestation = purposeOf tampered (Minting policy)
                reportOf answers purpose = either (renderEvaluationFailure purpose) (const "accepted") (answers Map.! purpose)
            evaluationRefusedAt application (reportOf real application) `shouldBe` True
            -- the same purpose, the script not run
            evaluationRefusedAt application (reportOf setUp application) `shouldBe` False
            -- an executed failure at a different purpose
            evaluationRefusedAt attestation (reportOf elsewhere attestation) `shouldBe` True
            evaluationRefusedAt application (reportOf elsewhere attestation) `shouldBe` False
            -- the index is the whole number, and the kind of purpose is the kind asked for
            evaluationRefusedAt (ConwayMinting (AsIx 2)) "minting purpose 12: ValidationFailure" `shouldBe` False
            evaluationRefusedAt (ConwayMinting (AsIx 2)) "spending purpose 2: ValidationFailure" `shouldBe` False
            evaluationRefusedAt (ConwayMinting (AsIx 2)) "minting purpose 2: ValidationFailure (...)" `shouldBe` True
  where
    hashProofPolicyOf registry =
        PolicyID (artifactScriptHash (observerHashProof (scriptsObservers (deploymentScripts registry))))
    outputsOfTx t = toList (t ^. bodyTxL . outputsTxBodyL)
    datumOfOutput out = out ^. datumTxOutL

    -- the application's spend of the request: where the holding, the donation and the configuration record are judged
    foldNegative params s tx edit changed = do
        let request = fst (outputAt (scBooking s) 0)
            registry = scRegistry s
            tampered = tx & edit
            answers = evaluated params (foldChain s) tampered
        evaluated params (foldChain s) tx `shouldSatisfy` accepts
        changed tampered `shouldNotBe` changed tx
        -- the request spend is the purpose that reads the holding, the donation and the configuration record
        refusedAt tx answers (SpendingOf request) `shouldBe` True
        acceptedAt tx answers (Minting (statePolicyIdOf registry)) `shouldBe` True

    statePolicyIdOf = statePolicyId

    -- the request's return validity: past the deadline of the booking
    returnValidity =
        interval
            { lowerSlot = SlotNo 1_625
            , upperSlot = SlotNo 1_650
            , lowerPosixMs = upperPosixMs interval + 600_000
            , upperPosixMs = upperPosixMs interval + 625_000
            }

    -- the return of the first request of a scenario, paid by a wallet other than the one the refund goes to, so that the change cannot make up a refund that is wrong
    returner = walletOf 0x12

    returnOf s validity = fst <$> built (returnRequests pricedParameters (scRegistry s) (scReferences s) returner (returned s) validity (payerAddress (scPayer s)) Map.empty)

    -- what the ledger resolves the return against
    returnChain s = Map.fromList (payerFunds returner) <> foldChain s

    returnBurningOf s validity = do
        let booking = scBooking s
            held = outputAt booking (length (scRecords s))
        fst <$> built (returnRequestsBurning pricedParameters (scRegistry s) (scReferences s) (afterTx (scPayer s) booking) (returned s) validity (payerAddress (scPayer s)) [held] Map.empty)

    returned s = case scRecords s of
        record : _ -> Booking (outputAt (scBooking s) 0) record interval
        [] -> error "a scenario with a request"

    -- an edit of the return: applied, refused by the application's spend of the request (the window and the money routed are judged there), the burn of the approval left accepted
    returnNegative params s tx edit changed = do
        let request = fst (outputAt (scBooking s) 0)
            application = Minting (applicationPolicyId (scRegistry s))
            tampered = tx & edit
            answers = evaluated params (returnChain s) tampered
        evaluated params (returnChain s) tx `shouldSatisfy` accepts
        changed tampered `shouldNotBe` changed tx
        refusedAt tx answers (SpendingOf request) `shouldBe` True
        acceptedAt tx answers application `shouldBe` True

    burning = do
        s <- scenarioWith publish double
        let booking = scBooking s
            changeOut = outputAt booking (length (scRecords s))
            holder = afterTx (scPayer s) booking
        (burn, _) <- built (burnAttestations pricedParameters (scRegistry s) (scReferences s) holder [changeOut] Map.empty)
        pure (s, burn, Map.fromList (toList (producedBy booking)) <> chainOf s)

-- | The datum of an output with its nested datum rewritten.
retargetDatum :: (PLC.Data -> PLC.Data) -> Datum ConwayEra -> Datum ConwayEra
retargetDatum edit = \case
    Datum binary -> let Data plc = binaryDataToData binary in mkInlineDatum (edit plc)
    other -> other

swapFirstTwo :: StrictSeq.StrictSeq a -> StrictSeq.StrictSeq a
swapFirstTwo outputs = case toList outputs of
    a : b : rest -> StrictSeq.fromList (b : a : rest)
    other -> StrictSeq.fromList other

replaceRedeemer ::
    Word32 ->
    PLC.Data ->
    Redeemers ConwayEra ->
    Redeemers ConwayEra
replaceRedeemer position new (Redeemers redeemers) =
    Redeemers (Map.adjust (\(_, units) -> (Data new, units)) (ConwayMinting (AsIx position)) redeemers)

{- | The transaction spending one more input, with the redeemer of the input it is modelled on, and every spending redeemer
re-indexed to the enlarged set of inputs: a fold that also spends an output of the state script.
-}
withExtraSpend :: TxIn -> TxIn -> ConwayTx -> ConwayTx
withExtraSpend extra like tx =
    tx
        & bodyTxL . inputsTxBodyL .~ inputs'
        & witsTxL . rdmrsTxWitsL .~ Redeemers (Map.fromList (reindexed <> [(ConwaySpending (indexOf extra), v) | Just v <- [Map.lookup (ConwaySpending (AsIx (fromIntegral (Set.findIndex like inputs)))) declared]]))
  where
    inputs = tx ^. bodyTxL . inputsTxBodyL
    inputs' = Set.insert extra inputs
    Redeemers declared = tx ^. witsTxL . rdmrsTxWitsL
    indexOf ref = AsIx (fromIntegral (Set.findIndex ref inputs'))
    reindexed =
        [ case purpose of
            ConwaySpending (AsIx i) -> (ConwaySpending (indexOf (Set.elemAt (fromIntegral i) inputs)), v)
            other -> (other, v)
        | (purpose, v) <- Map.toList declared
        ]

-- | An edit of the first of a sequence.
onFirst :: (a -> a) -> StrictSeq.StrictSeq a -> StrictSeq.StrictSeq a
onFirst edit outputs = case toList outputs of
    first : rest -> StrictSeq.fromList (edit first : rest)
    [] -> outputs

{- | An edit of the output a fold pays the registration's holding to: the one equal to the holding the registry commits to.
Singular's fold does not put the holding first, so it is found by what it is.
-}
onHolding :: Scenario -> (TxOut ConwayEra -> TxOut ConwayEra) -> StrictSeq.StrictSeq (TxOut ConwayEra) -> StrictSeq.StrictSeq (TxOut ConwayEra)
onHolding s edit = fmap (\out -> if out == deliveredHolding (scRegistry s) (firstRecord s) then edit out else out)
