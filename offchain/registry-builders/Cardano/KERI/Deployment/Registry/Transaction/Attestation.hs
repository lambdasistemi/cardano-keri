{-# LANGUAGE DataKinds #-}

{- |
Module      : Cardano.KERI.Deployment.Registry.Transaction.Attestation
Description : The transactions of the freshness attestation: mint, claim, burn (#731)

The builders of the attestation minting policy @freshness_attestation@ (slice 2), which attests that witness-signed key-state replies
equal an identifier's checkpoint at a date.

A mint is built from the replies of the identifier's witnesses as a keripy CESR stream ('mintRequest', which reads the stream with the
codec of the policy and finds each witness's position in the checkpoint's list), the checkpoint output found through the ledger
provider's query ('findCheckpoint'), and a transaction whose upper validity bound is finite ('mintAttestation'): the policy reads the
checkpoint as a reference input and judges the replies against the last valid instant of the transaction. The one token it mints is
named by the facts the replies verify (D1), and is paid, with the record of those facts as its inline datum, to the payer.

The datum carries no authority (D17): a consumer hashes it and looks for the token of that name under the policy, so a datum that is
not the record only fails to match. That the datum holds the record is a convention of this builder and not a rule of the policy; a
token moved without its datum needs its facts from elsewhere (the mint redeemer is on chain).

'mintAttestation' judges the replies with the Haskell counterpart of the policy before it builds: replies the chain would refuse are
refused here, with the Lean's clause. 'claimAttestation' builds the mint of a stated name without judging it, so that a test can show
the chain refusing what the builder would not build.

The policy is published as a reference script when the caller has the output that holds it (D16); otherwise it is carried in the
witnesses.
-}
module Cardano.KERI.Deployment.Registry.Transaction.Attestation (
    AttestationContext (..),
    AttestationPolicy (..),
    AttestationError (..),
    contextOfDeployment,
    deriveFreshnessPolicy,
    mintRedeemerData,
    observedOutputOf,
    mintRequest,
    OutputReader,
    findCheckpoint,
    mintAttestation,
    claimAttestation,
    burnAttestation,
    burnAttestationUntil,
    burnQuantitiesUntil,
    attestationHeld,
    unitsOf,
) where

import Cardano.Crypto.Hash (hashFromBytes, hashToBytes)
import Cardano.KERI.AID.Application (
    Credential (..),
    OutputReference,
    RegistryIdentity (..),
    activeTokenName,
    outputReferenceData,
    stateTokenName,
 )
import Cardano.KERI.AID.Consumer (ObservedOutput (..), OutputDatum (..))
import Cardano.KERI.AID.Freshness (
    Position (..),
    attestationData,
    attestationName,
    livePosition,
 )
import Cardano.KERI.AID.Freshness.Mint (MintRedeemer (..), MintRefusal, UpperBound (..), mintVerdict)
import Cardano.KERI.AID.Freshness.Reply (
    AssembleError,
    Carried (..),
    CodecError,
    ReplyParts (..),
    assemble,
    parseStream,
 )
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.Deployment.Registry.Transaction.Balance (
    Funding (..),
    balanced,
    firstFunded,
    fundings,
    hashProofExUnits,
    redeemerMap,
    scriptExUnits,
    tokenValue,
 )
import Cardano.KERI.Deployment.Registry.Transaction.Types (
    Budgets,
    BuiltTransaction,
    Payer (..),
    RegistryDeployment,
    RegistryTransactionError (..),
    ValidityPlan (..),
    applicationPolicyId,
    endOnly,
    scriptOfProgram,
    statePolicyId,
    validityOf,
 )
import Cardano.KERI.Deployment.Script (
    Blueprint,
    ScriptArtifact (..),
    mkAppliedArtifact,
    requireValidator,
 )
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.Alonzo.Scripts (AsIx (..))
import Cardano.Ledger.Alonzo.TxBody (scriptIntegrityHashTxBodyL)
import Cardano.Ledger.Alonzo.TxWits (TxDats (..))
import Cardano.Ledger.Api.Tx (mkBasicTx, witsTxL)
import Cardano.Ledger.Api.Tx.Body (
    mintTxBodyL,
    mkBasicTxBody,
    referenceInputsTxBodyL,
    vldtTxBodyL,
 )
import Cardano.Ledger.Api.Tx.Out (TxOut, addrTxOutL, coinTxOutL, datumTxOutL, getMinCoinTxOut, mkBasicTxOut, valueTxOutL)
import Cardano.Ledger.Api.Tx.Wits (rdmrsTxWitsL, scriptTxWitsL)
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Conway.Scripts (ConwayPlutusPurpose (..))
import Cardano.Ledger.Core (PParams)
import Cardano.Ledger.Credential qualified as Ledger
import Cardano.Ledger.Hashes (ScriptHash (..))
import Cardano.Ledger.Keys (KeyHash (..))
import Cardano.Ledger.Mary.Value (AssetName (..), MaryValue (..), MultiAsset (..), PolicyID (..))
import Cardano.Ledger.Plutus.Language (Language (PlutusV3))
import Cardano.Ledger.TxIn (TxIn)
import Cardano.Node.Client.Ledger (ConwayTx)
import Cardano.Node.Client.Provider (SlotNo)
import Cardano.Tx.Balance (computeScriptIntegrity)
import Control.Monad (forM_, when)
import Data.Bifunctor (first)
import Data.ByteString (ByteString)
import Data.ByteString.Short qualified as SBS
import Data.List (nub)
import Data.Map.Strict qualified as Map
import Data.Maybe (isJust)
import Data.Set qualified as Set
import Lens.Micro ((&), (.~), (^.))
import PlutusCore.Data (Data (..))
import Singular.Registry.LedgerProvider (OutputQuery (..), Outputs, ReadFailure)
import Singular.Registry.TxBuilder.Internal (mkInlineDatum)
import Singular.State.Assemble (inlineDatumOf)

-- | The two release constants the policy is applied to: the state policy and the application policy of the registries a release creates.
data AttestationContext = AttestationContext
    { acStatePolicy :: !ByteString
    , acApplicationPolicy :: !ByteString
    }
    deriving stock (Eq, Show)

-- | The policy applied to the context, and the output that publishes it as a reference script when it is published.
data AttestationPolicy = AttestationPolicy
    { policyArtifact :: !ScriptArtifact
    , policyReference :: !(Maybe (TxIn, TxOut ConwayEra))
    }

-- | Why no transaction is built.
data AttestationError
    = -- | the stream of replies is not a stream of keripy key-state replies
      ReplyStreamRefused !CodecError
    | -- | the replies cannot be put in one transaction: the Lean's clause where it has one
      RepliesRefused !AssembleError
    | -- | the replies state another identifier than the one asked for
      RepliesAreOfAnotherIdentifier
    | -- | the provider could not be read
      CheckpointNotRead !ReadFailure
    | -- | no output holds the identifier's representative asset
      NoCheckpointHolder
    | -- | several outputs hold it, and none is chosen
      SeveralCheckpointHolders !Int
    | -- | the one holder is not a live version 2 checkpoint with one unit of the asset
      CheckpointIsNotLive
    | -- | the replies are refused by the policy, with the Lean's clause
      MintRefused !MintRefusal
    | -- | a burn of no name: nothing is asked of the policy
      NoNameToBurn
    | -- | the outputs given do not hold the unit of this name
      NothingHeldToBurn !ByteString
    | -- | the transaction could not be built
      BuildRefused !RegistryTransactionError
    deriving stock (Eq, Show)

-- | The constants of a deployment's registries: the policies of its state and its application.
contextOfDeployment :: RegistryDeployment -> AttestationContext
contextOfDeployment deployment =
    AttestationContext (policyBytes (statePolicyId deployment)) (policyBytes (applicationPolicyId deployment))
  where
    policyBytes (PolicyID (ScriptHash h)) = hashToBytes h

{- | The attestation policy of the blueprint, applied to the two release constants. The blueprint declares the two parameters; an
application that does not supply them is refused before any hash is derived.
-}
deriveFreshnessPolicy :: Blueprint -> AttestationContext -> Either String ScriptArtifact
deriveFreshnessPolicy blueprint AttestationContext{..} = do
    (validator, program) <-
        requireValidator blueprint "freshness_attestation.freshness_attestation.mint" "freshness-attestation"
    mkAppliedArtifact "freshness-attestation" "minting-policy" validator [B acStatePolicy, B acApplicationPolicy] program

{- | The redeemer of a mint as the policy reads it: the registry's seed, the identifier, the facts the replies share and the parts of
each reply, in the order of the Aiken declarations (@freshness_mint.MintRedeemer@, @Carried@ and @ReplyParts@).
-}
mintRedeemerData :: MintRedeemer -> Data
mintRedeemerData MintRedeemer{..} =
    Constr 0 [outputReferenceData rdSeed, B rdAid, carriedData rdCarried, List (map partsData rdReplies)]
  where
    carriedData Carried{..} =
        Constr
            0
            [ B cdS
            , B cdP
            , B cdD
            , B cdEt
            , B cdKt
            , List (map B cdK)
            , B cdNt
            , List (map B cdN)
            , B cdBt
            , List (map B cdB)
            , B cdC
            , B cdEeS
            , B cdEeD
            , B cdBr
            , B cdBa
            , B cdDi
            ]
    partsData ReplyParts{..} = Constr 0 [I rpPosition, B rpWitness, B rpSaid, B rpDt, B rpF, B rpAdt, B rpSignature]

-- | What the library reads of an output the chain holds: its credential, its assets and its datum, as the Plutus data the ledger stores.
observedOutputOf :: TxOut ConwayEra -> ObservedOutput
observedOutputOf out =
    ObservedOutput
        { ooCredential = case out ^. addrTxOutL of
            Addr _ (Ledger.ScriptHashObj (ScriptHash h)) _ -> ScriptCredential (hashToBytes h)
            Addr _ (Ledger.KeyHashObj (KeyHash h)) _ -> KeyCredential (hashToBytes h)
            _ -> KeyCredential mempty
        , ooAssets =
            let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
             in [ (hashToBytes policy, SBS.fromShort name, quantity)
                | (PolicyID (ScriptHash policy), byName) <- Map.toList assets
                , (AssetName name, quantity) <- Map.toList byName
                ]
        , ooDatum = maybe DatumAbsent (DatumInline . canonicalCborData) (inlineDatumOf out)
        }

{- | The redeemer of a mint of the replies of a CESR stream against the checkpoint output: the stream is read, the position of each
witness in the checkpoint's list found, and the facts the replies share carried once. The stream's replies must state the identifier
asked for.
-}
mintRequest ::
    OutputReference ->
    ByteString ->
    TxOut ConwayEra ->
    ByteString ->
    Either AttestationError MintRedeemer
mintRequest seed aid checkpoint stream = do
    position <- maybe (Left CheckpointIsNotLive) Right (inlineDatumOf checkpoint >>= livePosition)
    signed <- first ReplyStreamRefused (parseStream stream)
    (stated, carried, parts) <- first RepliesRefused (assemble (psWitnesses position) signed)
    when (stated /= aid) (Left RepliesAreOfAnotherIdentifier)
    pure MintRedeemer{rdSeed = seed, rdAid = aid, rdCarried = carried, rdReplies = parts}

-- | A read of the ledger provider's outputs, as Singular's session gives it.
type OutputReader m = OutputQuery -> m (Either ReadFailure Outputs)

{- | The checkpoint of an identifier: the one output the provider says holds one unit of its representative asset, with an inline
datum that is a live version 2 checkpoint. None, several, or a holder that is not live is refused: the builder chooses among nothing.
-}
findCheckpoint ::
    (Monad m) =>
    OutputReader m ->
    AttestationContext ->
    OutputReference ->
    ByteString ->
    m (Either AttestationError (TxIn, TxOut ConwayEra))
findCheckpoint reader AttestationContext{..} seed aid =
    case hashFromBytes acStatePolicy of
        Nothing -> pure (Left (BuildRefused (BalanceRefused "the state policy of the context is not a script hash")))
        Just statePolicy -> do
            let policy = PolicyID (ScriptHash statePolicy)
                quantityOfAsset out =
                    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
                     in sum [quantity | Just byName <- [Map.lookup policy assets], (AssetName n, quantity) <- Map.toList byName, SBS.fromShort n == name]
            answer <- reader (HoldingAsset (policy, AssetName (SBS.toShort name)))
            pure $ case answer of
                Left failure -> Left (CheckpointNotRead failure)
                Right outputs -> case [holder | holder@(_, out) <- outputs, quantityOfAsset out > 0] of
                    [] -> Left NoCheckpointHolder
                    [holder@(_, out)]
                        | quantityOfAsset out == 1 && isLive out -> Right holder
                        | otherwise -> Left CheckpointIsNotLive
                    several -> Left (SeveralCheckpointHolders (length several))
  where
    name = activeTokenName (RegistryIdentity acStatePolicy (stateTokenName seed acApplicationPolicy)) aid
    isLive out = isJust (inlineDatumOf out >>= livePosition)

{- | The mint of the attestation the replies make, valid until the upper bound of the plan, paid to the payer. The replies are judged
first, at the last valid instant of the transaction, with the Haskell counterpart of the policy: replies the chain would refuse are
refused here, with the Lean's clause, and nothing is built. The units a caller measured declare the budget of the policy.
-}
mintAttestation ::
    PParams ConwayEra ->
    AttestationContext ->
    AttestationPolicy ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    MintRedeemer ->
    ValidityPlan ->
    Budgets ->
    Either AttestationError BuiltTransaction
mintAttestation parameters AttestationContext{..} policy payer checkpoint request plan budgets = do
    attested <-
        first MintRefused $
            mintVerdict
                acStatePolicy
                acApplicationPolicy
                request
                [observedOutputOf (snd checkpoint)]
                (Just (UpperBound (upperPosixMs plan) False))
    claimAttestation
        parameters
        policy
        payer
        checkpoint
        request
        (attestationName attested)
        (attestationData attested)
        plan
        budgets

{- | The mint of a stated name with a stated datum, valid until the upper bound of the plan, paid to the payer: nothing judges whether the
replies are what the name says. The chain does; this is what a test hands the chain to see it refuse.
-}
claimAttestation ::
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    (TxIn, TxOut ConwayEra) ->
    MintRedeemer ->
    ByteString ->
    Data ->
    ValidityPlan ->
    Budgets ->
    Either AttestationError BuiltTransaction
claimAttestation parameters policy payer checkpoint request name facts plan budgets =
    first BuildRefused $ do
        built <- firstFunded budgets (fundings (payerRules payer) [] (payerFunds payer)) attempt
        pure (built, Set.singleton purpose)
  where
    artifact = policyArtifact policy
    policyId = PolicyID (artifactScriptHash artifact)
    minted = tokenValue policyId name 1
    purpose = onlyPolicyPurpose
    resolved = checkpoint : maybe [] pure (policyReference policy)
    output = holding parameters (payerAddress payer) minted facts
    attempt measured funding =
        let redeemers = redeemerMap measured [(purpose, mintRedeemerData request, hashProofExUnits)]
         in balanced
                parameters
                resolved
                (fundingInputs funding)
                [output]
                (payerAddress payer)
                funding
                ( carrying
                    policy
                    ( mkBasicTx
                        ( mkBasicTxBody
                            & mintTxBodyL .~ minted
                            & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                            & vldtTxBodyL .~ validityOf plan
                            & scriptIntegrityHashTxBodyL
                                .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                        )
                        & witsTxL . rdmrsTxWitsL .~ redeemers
                    )
                )

{- | The burn of the units of the given names that the outputs given hold, all of them: the outputs are spent and nothing is paid for them.
A name no output holds is refused before anything is built; the policy itself checks nothing of a burn, the ledger's balance does. It is valid for ever: see
'burnAttestationUntil' for one that ends.
-}
burnAttestation ::
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    [(TxIn, TxOut ConwayEra)] ->
    [ByteString] ->
    Budgets ->
    Either AttestationError BuiltTransaction
burnAttestation = burnAttestationUntil Nothing

{- | The same burn, valid until the exclusive upper slot given: a bundle staged for an external signer carries a finite upper bound on every body, and a
body without one is not staged.
-}
burnAttestationUntil ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    [(TxIn, TxOut ConwayEra)] ->
    [ByteString] ->
    Budgets ->
    Either AttestationError BuiltTransaction
burnAttestationUntil end parameters policy payer held names budgets = do
    when (null names) (Left NoNameToBurn)
    units <- traverse (unitHeld policy held) (nub names)
    burnQuantitiesUntil end parameters policy payer held [] units budgets

{- | A burn of the quantities stated: each unit named is burnt that many times, and the outputs given are spent, whatever else they hold returning to the payer. A quantity
below one, or above what the outputs hold, is refused as the unit not being held. One burn action of the model burns one unit; a caller that means that asks for one.
-}
burnQuantitiesUntil ::
    Maybe SlotNo ->
    PParams ConwayEra ->
    AttestationPolicy ->
    Payer ->
    [(TxIn, TxOut ConwayEra)] ->
    -- | the outputs the burn pays besides the payer's change: what an output it spends holds of the policy goes on holding it, with its datum
    [TxOut ConwayEra] ->
    [(ByteString, Integer)] ->
    Budgets ->
    Either AttestationError BuiltTransaction
burnQuantitiesUntil end parameters policy payer held continuing units budgets = do
    when (null units) (Left NoNameToBurn)
    forM_ units $ \(name, quantity) -> do
        total <- snd <$> unitHeld policy held name
        when (quantity < 1 || quantity > total) (Left (NothingHeldToBurn name))
    let burned = foldMap (\(name, quantity) -> tokenValue policyId name (negate quantity)) units
        purpose = onlyPolicyPurpose
        resolved = maybe [] pure (policyReference policy)
        attempt measured funding =
            let redeemers = redeemerMap measured [(purpose, Constr 0 [], scriptExUnits)]
             in balanced
                    parameters
                    resolved
                    (held <> fundingInputs funding)
                    continuing
                    (payerAddress payer)
                    funding
                    ( carrying
                        policy
                        ( mkBasicTx
                            ( mkBasicTxBody
                                & mintTxBodyL .~ burned
                                & referenceInputsTxBodyL .~ Set.fromList (map fst resolved)
                                & vldtTxBodyL .~ endOnly end
                                & scriptIntegrityHashTxBodyL
                                    .~ computeScriptIntegrity (Set.singleton PlutusV3) parameters redeemers (TxDats mempty)
                            )
                            & witsTxL . rdmrsTxWitsL .~ redeemers
                        )
                    )
    built <- first BuildRefused (firstFunded budgets (fundings (payerRules payer) (map fst held) (payerFunds payer)) attempt)
    pure (built, Set.singleton purpose)
  where
    policyId = PolicyID (artifactScriptHash (policyArtifact policy))

-- | The name and the quantity of the unit the outputs hold, or that they hold none.
unitHeld :: AttestationPolicy -> [(TxIn, TxOut ConwayEra)] -> ByteString -> Either AttestationError (ByteString, Integer)
unitHeld policy held name = case sum [quantity | (_, out) <- held, (n, quantity) <- unitsOf (PolicyID (artifactScriptHash (policyArtifact policy))) out, n == name] of
    0 -> Left (NothingHeldToBurn name)
    quantity -> Right (name, quantity)

-- | The minting purpose of a transaction of these builders: its mint map holds the attestation policy alone, so the purpose is at index 0.
onlyPolicyPurpose :: ConwayPlutusPurpose AsIx ConwayEra
onlyPolicyPurpose = ConwayMinting (AsIx 0)

-- | The names of the attestation tokens an output holds.
attestationHeld :: AttestationPolicy -> TxOut ConwayEra -> [ByteString]
attestationHeld policy out =
    [name | (name, quantity) <- unitsOf (PolicyID (artifactScriptHash (policyArtifact policy))) out, quantity > 0]

-- | The names and quantities an output holds under a policy.
unitsOf :: PolicyID -> TxOut ConwayEra -> [(ByteString, Integer)]
unitsOf policy out =
    let MaryValue _ (MultiAsset assets) = out ^. valueTxOutL
     in [(SBS.fromShort n, quantity) | Just byName <- [Map.lookup policy assets], (AssetName n, quantity) <- Map.toList byName]

{- | An output of an address that holds the value and an inline datum at its own minimum lovelace: the minimum depends on the datum, which
is set before it is priced.
-}
holding :: PParams ConwayEra -> Addr -> MultiAsset -> Data -> TxOut ConwayEra
holding parameters address minted datum =
    let probe = mkBasicTxOut address (MaryValue (Coin 0) minted) & datumTxOutL .~ mkInlineDatum datum
        atFirst = getMinCoinTxOut parameters probe
        atSecond = getMinCoinTxOut parameters (probe & coinTxOutL .~ atFirst)
     in probe & coinTxOutL .~ max atFirst atSecond

-- | The policy's script in the witnesses, unless it is read from the output that publishes it.
carrying :: AttestationPolicy -> ConwayTx -> ConwayTx
carrying policy tx = case policyReference policy of
    Just _ -> tx
    Nothing ->
        tx
            & witsTxL . scriptTxWitsL
                .~ Map.singleton (artifactScriptHash artifact) (scriptOfProgram (artifactProgram artifact))
  where
    artifact = policyArtifact policy
