{-# LANGUAGE NumericUnderscores #-}
{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE TypeApplications #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryEncodersSpec
Description : the bytes the registry's encoders give, recorded from ckeri's own encoders, and what Singular's encoders give for the same inputs

Every value ckeri derived that Singular exports (the state, active and configuration token names, the state datum, the redeemers of the
state policy and of the state spend, the empty root and the leaves, the state policy and address, the approval names, the inline-datum
helpers, the script hash helpers and the hexadecimal rendering of bytes) has one table here: the inputs, and the bytes ckeri's encoder gave for
them, written down as literals. Both encoders are held to the table. The inputs include the edge cases of each encoding (empty and long byte
strings, the smallest and the largest valid output index, a zero and a maximal hash) and more than one value on every axis, so an exchange of two
arguments does not give the bytes of the other order.

The expected bytes are literals recorded once from ckeri's encoders before any of them was replaced; none is computed by the code under test.
Where ckeri's encoder has since been deleted, its table stays and only Singular's encoder is held to it.
-}
module Cardano.KERI.Deployment.RegistryEncodersSpec (spec) where

import Cardano.Crypto.Hash (hashFromBytes)
import Cardano.KERI.AID.Application qualified as K
import Cardano.KERI.AID.E2E.Mpf qualified as Mpf
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Cardano.KERI.Deployment.Registry (RegistryScripts (..), seedInput, stateTokenName)
import Cardano.KERI.Deployment.Registry.Command.Common qualified as Common
import Cardano.KERI.Deployment.Registry.Derivation (DerivationRefusal (..), renderDerivationRefusal)
import Cardano.KERI.Deployment.Registry.Transaction.Types qualified as Tx
import Cardano.KERI.Deployment.RegistryBookingChain (World (..), newWorld, worldDeployment)
import Cardano.KERI.Deployment.RegistryDeploySpec (testTerms, walletAddress)
import Cardano.KERI.Deployment.RegistryTestSupport (registryScriptsOf)
import Cardano.KERI.Deployment.Script qualified as KeriScript
import Cardano.Ledger.Address (serialiseAddr)
import Cardano.Ledger.Api.Scripts.Data qualified as L
import Cardano.Ledger.Api.Tx.Out (TxOut, datumTxOutL, mkBasicTxOut)
import Cardano.Ledger.BaseTypes (Network (..), TxIx (..))
import Cardano.Ledger.Binary (serialize')
import Cardano.Ledger.Coin (Coin (..))
import Cardano.Ledger.Conway (ConwayEra)
import Cardano.Ledger.Core (eraProtVerHigh, hashScript)
import Cardano.Ledger.Hashes (ScriptHash (..), unsafeMakeSafeHash)
import Cardano.Ledger.Mary.Value (AssetName (..), PolicyID (..))
import Cardano.Ledger.TxIn (TxId (..), TxIn (..))
import Cardano.Ledger.Val (inject)
import Codec.Serialise (deserialise)
import Control.Monad (forM_)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Char8 qualified as B8
import Data.ByteString.Lazy qualified as BL
import Data.ByteString.Short qualified as SBS
import Data.List (isPrefixOf, tails)
import Data.Maybe (fromMaybe)
import Data.Text qualified as T
import Lens.Micro ((&), (.~))
import PlutusCore.Data (Data (..))
import PlutusLedgerApi.V3 qualified as V3
import PlutusTx.Builtins (fromBuiltin, toBuiltin)
import Singular.CLI.Inspect qualified as Inspect
import Singular.Registry.TrieState qualified as ST
import Singular.Registry.TxBuilder.Internal qualified as SI
import Singular.Registry.Types qualified as SR
import Singular.State.Assemble qualified as SAssemble
import Singular.State.Preimage qualified as SP
import Singular.State.Records qualified as SRec
import Singular.State.Script qualified as SS
import Test.Hspec

-- ---------------------------------------------------------------------------
-- Rendering
-- ---------------------------------------------------------------------------

type Rows = [(String, String)]

hexOf :: ByteString -> String
hexOf = B8.unpack . convertToBase Base16

fromHex :: String -> ByteString
fromHex text = either error id (convertFromBase Base16 (B8.pack text))

dataHex :: Data -> String
dataHex = hexOf . canonicalCborData

nameHex :: AssetName -> String
nameHex (AssetName name) = hexOf (SBS.fromShort name)

-- ---------------------------------------------------------------------------
-- Inputs
-- ---------------------------------------------------------------------------

ascending :: Int -> ByteString
ascending n = BS.pack (take n [1 ..])

hash32 :: [(String, ByteString)]
hash32 = [("zero", BS.replicate 32 0x00), ("ff", BS.replicate 32 0xff), ("ascending", ascending 32)]

-- | The output references: three transaction identifiers, and the indices that straddle every width up to the largest a ledger input has.
seeds :: [(String, ByteString, Integer)]
seeds =
    [ ("zero#0", BS.replicate 32 0x00, 0)
    , ("ff#1", BS.replicate 32 0xff, 1)
    , ("ascending#255", ascending 32, 255)
    , ("ascending#256", ascending 32, 256)
    , ("zero#65535", BS.replicate 32 0x00, 65_535)
    , ("ff#65535", BS.replicate 32 0xff, 65_535)
    ]

policies :: [(String, ByteString)]
policies = [("policy-zero", BS.replicate 28 0x00), ("policy-ff", BS.replicate 28 0xff), ("policy-ascending", ascending 28)]

names :: [(String, ByteString)]
names = [("name-empty", ""), ("name-1", "\x07"), ("name-32", BS.pack [0x41 .. 0x60])]

identities :: [(String, ByteString, ByteString)]
identities = [(p <> "/" <> n, policy, name) | (p, policy) <- policies, (n, name) <- names]

keys :: [(String, ByteString)]
keys = [("key-empty", ""), ("key-1", "\x01"), ("key-32", ascending 32), ("key-64", ascending 64)]

keriReference :: ByteString -> Integer -> K.OutputReference
keriReference = K.OutputReference

keriIdentity :: ByteString -> ByteString -> K.RegistryIdentity
keriIdentity = K.RegistryIdentity

ledgerInput :: ByteString -> Integer -> TxIn
ledgerInput transaction index =
    TxIn (TxId (unsafeMakeSafeHash (fromMaybe (error "a transaction id of 32 bytes") (hashFromBytes transaction)))) (TxIx (fromInteger index))

singularIdentity :: ByteString -> ByteString -> ST.RegistryIdentity
singularIdentity policy name = ST.RegistryIdentity (ST.StatePolicyId policy) (AssetName (SBS.toShort name))

-- ---------------------------------------------------------------------------
-- The proof steps of a fold, written as Plutus data and as Singular's values, independently
-- ---------------------------------------------------------------------------

branchBytes, prefixBytes, rootBytes, leafKeyBytes, leafValueBytes :: ByteString
branchBytes = BS.pack (take 128 (cycle [0x10 .. 0x2f]))
prefixBytes = "\x0a\x0b\x0c"
rootBytes = ascending 32
leafKeyBytes = BS.pack [0x90 .. 0xaf]
leafValueBytes = BS.replicate 32 0x5a

proofSteps :: [(String, [SR.ProofStep])]
proofSteps =
    [ ("no-proof", [])
    , ("branch", [SR.Branch 3 branchBytes])
    , ("leaf", [SR.Leaf 0 leafKeyBytes leafValueBytes])
    , ("three-steps", [SR.Branch 3 branchBytes, SR.Fork 2 (SR.Neighbor 5 prefixBytes rootBytes), SR.Leaf 0 leafKeyBytes leafValueBytes])
    ]

-- | The changes a fold can carry.
foldCases :: [(String, [SRec.Change])]
foldCases =
    [ ("no-change", [])
    , one "register" "no-proof" 0 2_000_000
    , one "register" "branch" 1 (2 ^ (40 :: Int))
    , one "register" "three-steps" 1 0
    , ("terminate-no-proof", [terminate "no-proof"])
    , ("terminate-leaf", [terminate "leaf"])
    , ("register-then-terminate", [register "no-proof" 0 2_000_000, terminate "no-proof"])
    , ("terminate-then-register", [terminate "no-proof", register "no-proof" 0 2_000_000])
    , ("two-registers", [register "branch" 0 7, register "three-steps" 1 8])
    ]
  where
    request = ledgerInput (ascending 32) 3
    key1 = ascending 32
    steps label = fromMaybe (error label) (lookup label proofSteps)
    register proof holding deposit = SRec.Register request key1 holding deposit (steps proof)
    terminate proof = SRec.Terminate request key1 (steps proof)
    one label proof holding deposit = (label <> "-" <> proof <> "-" <> show holding <> "-" <> show deposit, [register proof holding deposit])

-- ---------------------------------------------------------------------------
-- F1: the state token name
-- ---------------------------------------------------------------------------

stateTokenNamesKeri :: Rows
stateTokenNamesKeri = [(label <> "/" <> a, hexOf (K.stateTokenName (keriReference tx ix) application)) | (label, tx, ix) <- seeds, (a, application) <- policies]

stateTokenNamesSingular :: Rows
stateTokenNamesSingular = [(label <> "/" <> a, nameHex (SP.stateTokenName (ledgerInput tx ix) application)) | (label, tx, ix) <- seeds, (a, application) <- policies]

-- ---------------------------------------------------------------------------
-- F2: the active and the configuration token names
-- ---------------------------------------------------------------------------

activeTokenNamesKeri :: Rows
activeTokenNamesKeri = [(i <> "/" <> k, hexOf (K.activeTokenName (keriIdentity policy name) key)) | (i, policy, name) <- identities, (k, key) <- keys]

activeTokenNamesSingular :: Rows
activeTokenNamesSingular = [(i <> "/" <> k, nameHex (SP.activeTokenName (singularIdentity policy name) key)) | (i, policy, name) <- identities, (k, key) <- keys]

configurationTokenNamesSingular :: Rows
configurationTokenNamesSingular = [(i, nameHex (SP.configurationTokenName (singularIdentity policy name))) | (i, policy, name) <- identities]

-- ---------------------------------------------------------------------------
-- F3: the state datum
-- ---------------------------------------------------------------------------

stateDatumsSingular :: Rows
stateDatumsSingular = [(label, dataHex (SRec.stateDatum root)) | (label, root) <- hash32]

-- ---------------------------------------------------------------------------
-- F4: the redeemers of the state policy
-- ---------------------------------------------------------------------------

mintRedeemersSingular :: Rows
mintRedeemersSingular = [("genesis/" <> label <> "/" <> a, dataHex (SRec.genesisRedeemer (ledgerInput tx ix) application)) | (label, tx, ix) <- seeds, (a, application) <- take 2 policies] <> [("folded", dataHex SRec.foldedRedeemer)]

-- ---------------------------------------------------------------------------
-- F5: the redeemer of the state spend
-- ---------------------------------------------------------------------------

foldRedeemersSingular :: Rows
foldRedeemersSingular = [(label <> "/" <> seedLabel <> "/" <> a, dataHex (SRec.foldRedeemer (ledgerInput tx ix) application changes)) | (seedLabel, tx, ix) <- take 2 seeds, (a, application) <- take 2 policies, (label, changes) <- foldCases]

-- ---------------------------------------------------------------------------
-- F6: the empty root; F7: the leaves of the registry
-- ---------------------------------------------------------------------------

emptyRootKeri :: Rows
emptyRootKeri = [("empty-root", hexOf Mpf.emptyRoot), ("empty-root-length", show (BS.length Mpf.emptyRoot))]

emptyRootSingular :: Rows
emptyRootSingular = [("empty-root", hexOf SI.emptyRoot), ("empty-root-length", show (BS.length SI.emptyRoot))]

leavesSingular :: Rows
leavesSingular = [("active-leaf", hexOf SI.leafActive), ("terminal-leaf", hexOf SI.leafTerminal)]

-- ---------------------------------------------------------------------------
-- F8: the state policy and the state address of a registry
-- ---------------------------------------------------------------------------

-- | The registries the policy and the address are taken of: the test world's deployment, on each network. The state script is one constant of the release, so the policy does not vary with the application.
deployments :: IO [(String, Tx.RegistryDeployment)]
deployments = do
    deployment <- newWorld 1_000 >>= worldDeployment
    pure
        [ ("world/" <> network, deployment{Tx.deploymentNetwork = net})
        | (network, net) <- [("testnet", Testnet), ("mainnet", Mainnet)]
        ]

statePoliciesBuilt :: [(String, Tx.RegistryDeployment)] -> Rows
statePoliciesBuilt registries = [(label, hexOf (KeriScript.scriptHashBytes (let PolicyID hash = Tx.statePolicyId deployment in hash))) | (label, deployment) <- registries]

stateAddressesBuilt :: [(String, Tx.RegistryDeployment)] -> Rows
stateAddressesBuilt registries = [(label, hexOf (serialiseAddr (Tx.stateAddress deployment))) | (label, deployment) <- registries]

stateScriptOf :: Tx.RegistryDeployment -> SS.StateScript
stateScriptOf deployment = SS.StateScript (SI.scriptFromBytes "the state script" (scriptsStateProgram (Tx.deploymentScripts deployment))) SS.Attached

statePoliciesSingular :: [(String, Tx.RegistryDeployment)] -> Rows
statePoliciesSingular registries = [(label, hexOf (SI.scriptHashBytes (let PolicyID hash = SS.statePolicy (stateScriptOf deployment) in hash))) | (label, deployment) <- registries]

stateAddressesSingular :: [(String, Tx.RegistryDeployment)] -> Rows
stateAddressesSingular registries = [(label, hexOf (serialiseAddr (SS.stateAddress (Tx.deploymentNetwork deployment) (stateScriptOf deployment)))) | (label, deployment) <- registries]

-- ---------------------------------------------------------------------------
-- F9: the names of the approvals of a registration and of a termination, and the hash of a holding's initial datum
-- ---------------------------------------------------------------------------

holdings :: [(String, K.PlutusAddress, V3.Address)]
holdings =
    [ ("key", K.PlutusAddress (K.KeyCredential h0) Nothing, V3.Address (pubKey h0) Nothing)
    , ("script", K.PlutusAddress (K.ScriptCredential hF) Nothing, V3.Address (script hF) Nothing)
    , ("key+stake-key", K.PlutusAddress (K.KeyCredential hA) (Just (K.KeyCredential hF)), V3.Address (pubKey hA) (Just (V3.StakingHash (pubKey hF))))
    , ("script+stake-script", K.PlutusAddress (K.ScriptCredential h0) (Just (K.ScriptCredential hA)), V3.Address (script h0) (Just (V3.StakingHash (script hA))))
    ]
  where
    h0 = BS.replicate 28 0x00
    hF = BS.replicate 28 0xff
    hA = ascending 28
    pubKey = V3.PubKeyCredential . V3.PubKeyHash . toBuiltin
    script = V3.ScriptCredential . V3.ScriptHash . toBuiltin

initialDatums :: [(String, Data)]
initialDatums = [("empty-constructor", Constr 0 []), ("nested", Constr 0 [Constr 1 [I 3, B "abc"], List [I 1]])]

deposits :: [(String, Integer)]
deposits = [("deposit-0", 0), ("deposit-2^40", 2 ^ (40 :: Int))]

approvalKeys :: [(String, ByteString)]
approvalKeys = [("key-1", "\x01"), ("key-32", ascending 32)]

registrationApprovalsBuilt :: Rows
registrationApprovalsBuilt =
    [ (label, hexOf (Tx.registrationApprovalName (keriIdentity policy name) key address datum deposit))
    | (i, policy, name) <- take 3 identities
    , (k, key) <- approvalKeys
    , (h, address, _) <- holdings
    , (d, datum) <- initialDatums
    , (dep, deposit) <- deposits
    , let label = unwords [i, k, h, d, dep]
    ]

registrationApprovalsSingular :: Rows
registrationApprovalsSingular =
    [ (label, nameHex (SP.approvalName (SP.registrationPreimage key (singularIdentity policy name) address (SP.initialDatumHash datum) (V3.Lovelace deposit))))
    | (i, policy, name) <- take 3 identities
    , (k, key) <- approvalKeys
    , (h, _, address) <- holdings
    , (d, datum) <- initialDatums
    , (dep, deposit) <- deposits
    , let label = unwords [i, k, h, d, dep]
    ]

terminationApprovalsKeri :: Rows
terminationApprovalsKeri = [(i <> " " <> k, hexOf (K.terminationApprovalName (keriIdentity policy name) key)) | (i, policy, name) <- identities, (k, key) <- approvalKeys]

terminationApprovalsBuilt :: Rows
terminationApprovalsBuilt = [(i <> " " <> k, hexOf (Tx.terminationApprovalName (keriIdentity policy name) key)) | (i, policy, name) <- identities, (k, key) <- approvalKeys]

terminationApprovalsSingular :: Rows
terminationApprovalsSingular = [(i <> " " <> k, nameHex (SP.approvalName (SP.terminationPreimage key (singularIdentity policy name)))) | (i, policy, name) <- identities, (k, key) <- approvalKeys]

initialDatumHashesSingular :: Rows
initialDatumHashesSingular = [(label, hexOf (let V3.DatumHash hash = SP.initialDatumHash datum in fromBuiltin hash)) | (label, datum) <- initialDatums <> inlineDatums]

-- ---------------------------------------------------------------------------
-- F10: the inline datum of an output, written and read, and the Data of a value
-- ---------------------------------------------------------------------------

inlineDatums :: [(String, Data)]
inlineDatums =
    [ ("integer", I 42)
    , ("negative", I (-7))
    , ("bytes-empty", B "")
    , ("bytes-33", B (ascending 33))
    , ("list", List [I 1, B "", Constr 0 []])
    , ("constr-7", Constr 7 [I 5])
    , ("map", Map [(I 1, B "a"), (I 2, B "b")])
    ]

-- | The outputs the datum of an output is read from: one of each kind of datum.
outputsOf :: [(String, TxOut ConwayEra)]
outputsOf =
    [ ("inline/" <> label, base & datumTxOutL .~ SI.mkInlineDatum datum) | (label, datum) <- inlineDatums
    ]
        <> [ ("hash", base & datumTxOutL .~ L.DatumHash (unsafeMakeSafeHash (fromMaybe (error "a hash of 32 bytes") (hashFromBytes (ascending 32)))))
           , ("none", base)
           ]
  where
    base = mkBasicTxOut walletAddress (inject (Coin 5_000_000))

inlineDatumsWrittenSingular :: Rows
inlineDatumsWrittenSingular = [(label, hexOf (serialize' (eraProtVerHigh @ConwayEra) (SI.mkInlineDatum datum))) | (label, datum) <- inlineDatums]

inlineDatumsReadSingular :: Rows
inlineDatumsReadSingular = [(label, maybe "no-inline-datum" dataHex (SAssemble.inlineDatumOf out)) | (label, out) <- outputsOf]

dataOfValuesSingular :: Rows
dataOfValuesSingular =
    [ ("integer", dataHex (SI.toPlcData (42 :: Integer)))
    , ("bytes", dataHex (SI.toPlcData (toBuiltin (ascending 5))))
    , ("integers", dataHex (SI.toPlcData [1, 2, 300 :: Integer]))
    , ("integer-as-ledger-data", ledgerDataHex (SI.toLedgerData (42 :: Integer)))
    , ("integers-as-ledger-data", ledgerDataHex (SI.toLedgerData [1, 2, 300 :: Integer]))
    ]

ledgerDataHex :: L.Data ConwayEra -> String
ledgerDataHex (L.Data d) = dataHex d

-- ---------------------------------------------------------------------------
-- F11: the hash of a script, and the bytes of a script hash
-- ---------------------------------------------------------------------------

programs :: [(String, SBS.ShortByteString)]
programs = [("program-ascending", SBS.toShort (ascending 40)), ("program-ee", SBS.toShort (BS.replicate 33 0xee))]

scriptHashesOfProgramsKeri :: Rows
scriptHashesOfProgramsKeri = [(label, hexOf (KeriScript.scriptHashBytes (KeriScript.computeScriptHash program))) | (label, program) <- programs]

scriptHashesOfProgramsSingular :: Rows
scriptHashesOfProgramsSingular = [(label, hexOf (SI.scriptHashBytes (SI.computeScriptHash program))) | (label, program) <- programs]

scriptHashesOfScriptsBuilt :: Rows
scriptHashesOfScriptsBuilt = [(label, hexOf (SI.scriptHashBytes (hashScript @ConwayEra (Tx.scriptOfProgram program)))) | (label, program) <- programs]

scriptHashesOfScriptsSingular :: Rows
scriptHashesOfScriptsSingular = [(label, hexOf (SI.scriptHashBytes (hashScript @ConwayEra (SI.scriptFromBytes "a program" program)))) | (label, program) <- programs]

-- | Script hashes given as bytes, and what each encoder gives back as bytes.
scriptHashBytesKeri :: Rows
scriptHashBytesKeri = [(label, hexOf (KeriScript.scriptHashBytes (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes bytes))))) | (label, bytes) <- policies]

scriptHashBytesSingular :: Rows
scriptHashBytesSingular = [(label, hexOf (SI.scriptHashBytes (ScriptHash (fromMaybe (error "28 bytes") (hashFromBytes bytes))))) | (label, bytes) <- policies]

-- ---------------------------------------------------------------------------
-- F12: the hexadecimal rendering of bytes
-- ---------------------------------------------------------------------------

hexInputs :: [(String, ByteString)]
hexInputs =
    [ ("empty", "")
    , ("00", "\x00")
    , ("0f", "\x0f")
    , ("10", "\x10")
    , ("f0", "\xf0")
    , ("ff", "\xff")
    , ("each-nibble-edge", "\x00\x01\x0f\x10\xf0\xff")
    , ("ascending-32", ascending 32)
    ]

hexKeri :: Rows
hexKeri = [(label, Common.hex bytes) | (label, bytes) <- hexInputs]

hexSingular :: Rows
hexSingular = [(label, T.unpack (Inspect.hex bytes)) | (label, bytes) <- hexInputs]

-- | The policy ids the refusal of a registry the blueprint does not derive renders: the empty one, ones with leading zero bytes, a full one.
refusalPolicies :: [(String, ByteString)]
refusalPolicies = [("empty", ""), ("00", "\x00"), ("00-01-0f", "\x00\x01\x0f"), ("28-two-leading-zeros", BS.pack (0 : 0 : [3 .. 28])), ("28-ff", BS.replicate 28 0xff), ("28-ascending", ascending 28)]

refusalExpected :: [(String, ByteString)]
refusalExpected = [("expected-leading-zero", BS.pack (0 : [2 .. 28])), ("expected-ascending", ascending 28)]

-- | The two hexadecimal fields of the refusal text, the policy the blueprint derives and the one the token has.
refusalHexes :: DerivationRefusal -> String
refusalHexes refusal = fieldAfter "derives checkpoint validator " <> "|" <> fieldAfter "while the registry's configuration record names checkpoint validator "
  where
    text = renderDerivationRefusal refusal
    fieldAfter marker = case [rest | rest <- tails text, marker `isPrefixOf` rest] of
        rest : _ -> takeWhile (\c -> c /= ' ' && c /= '.') (drop (length marker) rest)
        [] -> "no such field"

refusalHexRows :: Rows
refusalHexRows =
    [(unwords [p, e], refusalHexes (RegistryPredatesAttestation (Right policy) Nothing expected)) | (p, policy) <- refusalPolicies, (e, expected) <- refusalExpected]
        <> [("derives-none " <> e, refusalHexes (RegistryPredatesAttestation (Left "no") Nothing expected)) | (e, expected) <- refusalExpected]

-- ---------------------------------------------------------------------------
-- The families
-- ---------------------------------------------------------------------------

-- | The registration approvals of the Lean vectors (lean/application-vectors.json): name, key, the initial datum as canonical CBOR, deposit, the datum hash and the approval name.
approvalVectors :: [(String, String, String, Integer, String, String)]
approvalVectors =
    [ ("approval", "454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550", "d87a9fd8799f582c454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c47687235500000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff", 15, "0600c5de826967d04aef7aa9d986b5dc8be700398efb7239480083b399048c6e", "16df829c60f09d10b2ca9e94790ec5123c2d45a17c69e9a66800544620334784")
    , ("approval-other-deposit", "454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550", "d87a9fd8799f582c454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c47687235500000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff", 16, "0600c5de826967d04aef7aa9d986b5dc8be700398efb7239480083b399048c6e", "abd4ba9461adbba96c3190a5a3fc9220f660dc0d28b7a1dbd8cf2cbd262ec6e0")
    , ("approval-other-aid", "4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f", "d87a9fd8799f582c4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f0000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff", 15, "64663b92795e9684fc729721f4c59913a1d75aaadd71c8c5ddaf7f191b932ae1", "88c1f0f2bc435f053b72b40e56af1cbeadcb625a75f1427fc1e021ed3b4dedc7")
    ]

{- | The behaviour change of the stage, for input no ledger can have: a seed whose output index is outside 0..65535 (a ledger input's index is 16 bits) or whose
transaction id is not 32 bytes is refused by name where its registry is derived, instead of being given a state token name for an output that cannot exist.
-}
seedExamples :: Spec
seedExamples = describe "the seed of a registry" $ do
    let tx = ascending 32
        refusedWith marker = either (isPrefixOf marker) (const False)
    it "names the ledger input at the largest output index" $
        seedInput (K.OutputReference tx 65_535) `shouldBe` Right (ledgerInput tx 65_535)
    it "refuses an output index above it, by name" $ do
        seedInput (K.OutputReference tx 65_536) `shouldSatisfy` refusedWith "seed-index-out-of-range"
        seedInput (K.OutputReference tx 4_294_967_295) `shouldSatisfy` refusedWith "seed-index-out-of-range"
    it "refuses a negative output index and a transaction id that is not 32 bytes, by name" $ do
        seedInput (K.OutputReference tx (-1)) `shouldSatisfy` refusedWith "seed-index-out-of-range"
        seedInput (K.OutputReference (BS.take 31 tx) 0) `shouldSatisfy` refusedWith "seed-transaction-id-malformed"
        seedInput (K.OutputReference (tx <> "\x21") 0) `shouldSatisfy` refusedWith "seed-transaction-id-malformed"
        seedInput (K.OutputReference tx 0) `shouldBe` Right (ledgerInput tx 0)
    it "gives the state token name of a seed that is an output, and refuses the name of one that is not" $ do
        fmap hexOf (stateTokenName (K.OutputReference tx 65_535) (ascending 28)) `shouldBe` Right (nameHex (SP.stateTokenName (ledgerInput tx 65_535) (ascending 28)))
        stateTokenName (K.OutputReference tx 65_536) (ascending 28) `shouldSatisfy` refusedWith "seed-index-out-of-range"
    it "is refused where the registry is derived, and accepted at the largest index" $ do
        blueprint <- worldBlueprint <$> newWorld 1_000
        registryScriptsOf testTerms (K.OutputReference tx 65_535) blueprint `shouldSatisfy` either (const False) (const True)
        registryScriptsOf testTerms (K.OutputReference tx 65_536) blueprint `shouldSatisfy` refusedWith "seed-index-out-of-range"

-- | One family: ckeri's encoder and Singular's, held to the recorded table.
family :: String -> Rows -> Rows -> Rows -> Spec
family title keri singular golden = describe title $ do
    it "has a recorded table with more than one row" $
        length golden `shouldSatisfy` (> 1)
    it "ckeri's encoder gives the recorded bytes" $
        keri `shouldBe` golden
    it "Singular's encoder gives the recorded bytes" $
        singular `shouldBe` golden

-- | A rendering held to a table, whichever helper it uses.
heldTo :: String -> Rows -> Rows -> Spec
heldTo title rows golden = describe title $ do
    it "has a recorded table with more than one row" $
        length golden `shouldSatisfy` (> 1)
    it "gives the recorded bytes" $
        rows `shouldBe` golden

-- | A family the builders now take from Singular through a function of their own: that function and Singular's are held to the table that stays.
adapted :: String -> Rows -> Rows -> Rows -> Spec
adapted title built singular golden = describe title $ do
    it "has a recorded table with more than one row" $
        length golden `shouldSatisfy` (> 1)
    it "the builders' function gives the recorded bytes" $
        built `shouldBe` golden
    it "Singular's encoder gives the recorded bytes" $
        singular `shouldBe` golden

-- | A family whose ckeri encoder has been deleted: Singular's is held to the table that stays.
singularOnly :: String -> Rows -> Rows -> Spec
singularOnly title singular golden = describe title $ do
    it "has a recorded table with more than one row" $
        length golden `shouldSatisfy` (> 1)
    it "Singular's encoder gives the recorded bytes" $
        singular `shouldBe` golden

spec :: Spec
spec = describe "the registry's encoders give the recorded bytes" $ do
    registries <- runIO deployments
    family "F1 the state token name" stateTokenNamesKeri stateTokenNamesSingular goldenStateTokenNames
    family "F2 the active token names" activeTokenNamesKeri activeTokenNamesSingular goldenActiveTokenNames
    singularOnly "F2 the configuration token names" configurationTokenNamesSingular goldenConfigurationTokenNames
    describe "the Lean vectors" $
        it "the configuration token is named from the registry" $
            nameHex (SP.configurationTokenName (singularIdentity (fromHex "70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d9dee3e8edf2f7") (fromHex "f89522d53ec5d471859825a00c59836263130e8cc4a59015a944371049139daf")))
                `shouldBe` "bbb895f9594c6a51a81fae044cfbc4549f82e213e22808b7f5bcf557260d535c"
    singularOnly "F3 the state datum" stateDatumsSingular goldenStateDatums
    singularOnly "F4 the redeemers of the state policy" mintRedeemersSingular goldenMintRedeemers
    singularOnly "F5 the redeemer of the state spend" foldRedeemersSingular goldenFoldRedeemers
    describe "the Lean numbering of the changes of a fold" $
        it "numbers the termination 1, after the registration 0, with the request, the key and the proof in that order" $
            dataHex (SRec.foldRedeemer (ledgerInput (ascending 32) 0) (ascending 28) [SRec.Terminate (ledgerInput (ascending 32) 0) "key" [SR.Leaf 0 leafKeyBytes leafValueBytes]])
                `shouldBe` dataHex (Constr 0 [Constr 0 [B (ascending 32), I 0], B (ascending 28), List [Constr 1 [Constr 0 [B (ascending 32), I 0], B "key", List [Constr 2 [I 0, B leafKeyBytes, B leafValueBytes]]]]])
    family "F6 the empty root" emptyRootKeri emptyRootSingular goldenEmptyRoot
    singularOnly "F7 the leaves" leavesSingular goldenLeaves
    adapted "F8 the state policy" (statePoliciesBuilt registries) (statePoliciesSingular registries) goldenStatePolicies
    adapted "F8 the state address" (stateAddressesBuilt registries) (stateAddressesSingular registries) goldenStateAddresses
    adapted "F9 the registration approvals" registrationApprovalsBuilt registrationApprovalsSingular goldenRegistrationApprovals
    family "F9 the termination approvals" terminationApprovalsKeri terminationApprovalsSingular goldenTerminationApprovals
    adapted "F9 the termination approvals, the builders' function" terminationApprovalsBuilt terminationApprovalsSingular goldenTerminationApprovals
    singularOnly "F9 the hash of an initial datum" initialDatumHashesSingular goldenInitialDatumHashes
    singularOnly "F10 an inline datum, written" inlineDatumsWrittenSingular goldenInlineDatumsWritten
    singularOnly "F10 an inline datum, read" inlineDatumsReadSingular goldenInlineDatumsRead
    singularOnly "F10 the Data of a value" dataOfValuesSingular goldenDataOfValues
    family "F11 the hash of a program" scriptHashesOfProgramsKeri scriptHashesOfProgramsSingular goldenScriptHashesOfPrograms
    adapted "F11 the hash of a script" scriptHashesOfScriptsBuilt scriptHashesOfScriptsSingular goldenScriptHashesOfScripts
    family "F11 the bytes of a script hash" scriptHashBytesKeri scriptHashBytesSingular goldenScriptHashBytes
    adapted "F12 the hexadecimal rendering of bytes" hexKeri hexSingular goldenHex
    heldTo "F12 the hexadecimal rendering in the refusal of a registry the blueprint does not derive" refusalHexRows goldenRefusalHexes
    describe "the Lean registration approval vectors" $
        forM_ approvalVectors $ \(name, key, datumHex, deposit, datumHash, approval) ->
            it ("the approval of the vector " <> name) $ do
                let datum = deserialise (BL.fromStrict (fromHex datumHex)) :: Data
                    registry = K.RegistryIdentity (fromHex "70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d9dee3e8edf2f7") (fromHex "f89522d53ec5d471859825a00c59836263130e8cc4a59015a944371049139daf")
                    holding = K.unstakedAddress (K.ScriptCredential (fromHex "bcc1c6cbd0d5dadfe4e9eef3f8fd02070c11161b20252a2f34393e43"))
                hexOf (let V3.DatumHash hash = SP.initialDatumHash datum in fromBuiltin hash) `shouldBe` datumHash
                hexOf (Tx.registrationApprovalName registry (fromHex key) holding datum deposit) `shouldBe` approval
    seedExamples

goldenStateTokenNames :: Rows
goldenStateTokenNames =
    [ ("zero#0/policy-zero", "795b4198661def38511a7885a2d27d13dcfbcf8c2721003891bee42516ee0474")
    , ("zero#0/policy-ff", "914ec21875bb09f65249e580f51e24f0907b912f451ab75d17f1f69bafbe6ccd")
    , ("zero#0/policy-ascending", "ec75d8bc0495a1f44ff48bfe786f5e6044e219f72686f1619ff7c510537dbb84")
    , ("ff#1/policy-zero", "60b7da4e508620c2ed3e45ff2c0874710a6d3a21519235208b95fac93313ffbe")
    , ("ff#1/policy-ff", "c0806886950cc4715c7d5be96d0b140e45bbf1fd03352c43a85b72e56266ad1d")
    , ("ff#1/policy-ascending", "faaa77f13e292864969ba6fb2c8584ec583178457bc6a0d13608c9e217870f11")
    , ("ascending#255/policy-zero", "b0ed1c1b45b016a38fa50f94d63480d186c3a060510303d2b699cdb27e1e19e1")
    , ("ascending#255/policy-ff", "c621773e6f2ad6a7da96a54072c0b3921c70b9ee20e6225ff39a4b25cbbc438d")
    , ("ascending#255/policy-ascending", "42b1b578e20aeb3159327ecf8236ad52b40f983cf0eb8f170bb0e6591a0ab5b6")
    , ("ascending#256/policy-zero", "8cd1ad68bfd8c180bc6a219f0e03787b754266d1c37488b33fb02729e2c41e81")
    , ("ascending#256/policy-ff", "dc729bffc2b3a4ee3bb5a20f52875b6d74d01d25f80e6316ef7cca915e00ff13")
    , ("ascending#256/policy-ascending", "ea7073ac8cca70e3429238a0be25b95aa8619f9da061df88880bad65fc0515f0")
    , ("zero#65535/policy-zero", "d8030855a603cdaed9f034bea88d672871d5f68f79d4a9c9a61b684c8b26b3e6")
    , ("zero#65535/policy-ff", "fcd9cf68c178656af33cabf6ae2d690a19a13410a86b0b4da71398d13b3ba608")
    , ("zero#65535/policy-ascending", "993b79367cdf32682ff76f1a87a218909dc1959fc8410f1e2477e0bc8e26938c")
    , ("ff#65535/policy-zero", "e9de35dec5a730b5547d0e2f85a6f4cba718dd98f4289288dc18b8236b06bafa")
    , ("ff#65535/policy-ff", "328e447413d4388e30e8e89b3129155371ca28a2e823c4b6479de5e68ccd12be")
    , ("ff#65535/policy-ascending", "9a75b69d4e846add34f883e066581fbf4a76a2d72e74a139e870d92df8557991")
    ]

goldenActiveTokenNames :: Rows
goldenActiveTokenNames =
    [ ("policy-zero/name-empty/key-empty", "121f325e634f1c0f99715f6283e53d11367fcadb0f7bc18256111c11c558ab1d")
    , ("policy-zero/name-empty/key-1", "798adf5bdd80f4f7c33a30b56d37dbe77a3586aa941945185b9bfceb3f85dd85")
    , ("policy-zero/name-empty/key-32", "dea85c1a028aec4a5ace597ece714c4780968dec2641b8e8ed062b5c72238a80")
    , ("policy-zero/name-empty/key-64", "cd14329d957b7749e9638bd169272839117e917de4f4123c71c7f93edd53976b")
    , ("policy-zero/name-1/key-empty", "41f58f08bd75b46ae40d353cba988e87d8f8ed4a7856f3cd645683fde226410b")
    , ("policy-zero/name-1/key-1", "10c3ad38d04294ce56904d239fb1ec92fc3d5ea707641fee2c84417c4dd46360")
    , ("policy-zero/name-1/key-32", "bf3ef8d958a7c3477f8af5f9a940cca6ae0e7baa8b84d520afbb026060efc921")
    , ("policy-zero/name-1/key-64", "246843f24b7d8074ab1448d3c7c89b0c056af755514ee7ab679345161b0f743a")
    , ("policy-zero/name-32/key-empty", "4343e6ad40eae351c7f54b1088502ab454dfd104a310a79f9d2d3cf52172b0e5")
    , ("policy-zero/name-32/key-1", "709b8af928cf4e2e2f7d65ae6d0fbc7103ad635101ca5777d4e7a43996ab4157")
    , ("policy-zero/name-32/key-32", "b1bea0e5357f2bbdfaf584cafe1fcfab16305a88992b531de410a7d4fdb951b7")
    , ("policy-zero/name-32/key-64", "8a7d79aac49efdd20b5d6c8f6b8fe27ea410bd4a041c0a3e2a1a03d5e243addf")
    , ("policy-ff/name-empty/key-empty", "3e70a4e58a8f3ca33e631593d98d91f0e51bbd3cdf76d25a1b119385f46e97dc")
    , ("policy-ff/name-empty/key-1", "566ee3df6e7f56d341648987e8343735ddb383066e39d76eb19d4b5662eb8ba1")
    , ("policy-ff/name-empty/key-32", "4ca03671400b3ca9a50b89f0e37fafa735da8cd0e198b32ee0937a1cbef28eab")
    , ("policy-ff/name-empty/key-64", "6196e4fef9e0639d36858c14b5b8cdebe781212b76a273d0445f88e60d40bb63")
    , ("policy-ff/name-1/key-empty", "4470ff4da2d245bb36aea8354ed0a8003bd5ca0e59153dd999063a06aa9db9ca")
    , ("policy-ff/name-1/key-1", "7b1cfc59cb198f1b47ea348895395851e88584e5db189b4f5dd027fb4da13948")
    , ("policy-ff/name-1/key-32", "10fe301a3093536b2ae50c02dbac1ef66cee64d4037ba2ab5da6afd9bd1171dc")
    , ("policy-ff/name-1/key-64", "e9df9de3c44e6c153c3cfbcbec50f43bf3f8cf7cf6a90b3c0cea03723dd95e2e")
    , ("policy-ff/name-32/key-empty", "b148b6fefd4122acfee47ac9584aa4325e64710429fd0b554249ed484ddabb5b")
    , ("policy-ff/name-32/key-1", "12898d852333fd17439b5684787024c859a38e4a8ce7799454c43f1b1943a760")
    , ("policy-ff/name-32/key-32", "c4ebd3d3ca6dbda908600dc38217475d64c2934adce436bdc7982a1e43b6b495")
    , ("policy-ff/name-32/key-64", "f590caffb44e09cf9affec0db6d99074c9a4f2d23bd22abbbccc4be6b0994902")
    , ("policy-ascending/name-empty/key-empty", "06bae7c59455373a2288a3b1cc8839c0a29db6b20d6c6cbdaac933e9c995d81b")
    , ("policy-ascending/name-empty/key-1", "92b04138806c8f71b06e202e481082ec430fc52bcd9f14ddf042506bb2dd016e")
    , ("policy-ascending/name-empty/key-32", "7ab77a8f00b89115da754f7bf8904258aca2c63be3f1a9b132b1999ce8778045")
    , ("policy-ascending/name-empty/key-64", "47e8107ba969530f1977bd4116685c8d107b02749f2a878363f67b72e83e8449")
    , ("policy-ascending/name-1/key-empty", "6c7be6cf231465b89b030d5f8310bdf267428314570c6904d0297a6d3ed7c9a4")
    , ("policy-ascending/name-1/key-1", "c65ce55bd4f6a7dece7a650751120a02e9b7293b67eace34de3fbf39c984390c")
    , ("policy-ascending/name-1/key-32", "7d926df5d2acefca6f523099a5514f9e236ddf3b74fd7b9db7fc5f8326aa008e")
    , ("policy-ascending/name-1/key-64", "d7ad5a1d028d8e7c28357d8f5d541149f656e8ab2a82aa4c5afd186516791a5b")
    , ("policy-ascending/name-32/key-empty", "fe4997893fc3841357062936c8384df251e728de9c70cada237a282194b29988")
    , ("policy-ascending/name-32/key-1", "19a495f41bc090bbacde39949737d1ef93a8f7115c17c4900deaf91e3493554c")
    , ("policy-ascending/name-32/key-32", "572bdfdcc580962415f4466e60d8de0b452a361e6415355ccd4c868f42656123")
    , ("policy-ascending/name-32/key-64", "4bba20e2aeb9d9160b5e3e97278d64b68a59fda472bc37940a0df35465764d96")
    ]

goldenConfigurationTokenNames :: Rows
goldenConfigurationTokenNames =
    [ ("policy-zero/name-empty", "b458fd3658b3cbe2d4d70d6d53d9107c3e18c1dabf55f1b35426e8aa5fc005bf")
    , ("policy-zero/name-1", "9ea866c3cfb70f26a7a0d965d4dcc021fc4e8a9e87c60aa9b98163c4c4c65c92")
    , ("policy-zero/name-32", "2443cfbacf7f67ba09f80698a7da508dd46ce9b1c5263cd474f277525a07412a")
    , ("policy-ff/name-empty", "f0ee908a213574ae77939baa3c9f07c799512465d2501811cc8f103db92e8be1")
    , ("policy-ff/name-1", "40bb6d839b42c4d1f27e970fb39a14ac60af13c539b64fc004fc4d54e6009747")
    , ("policy-ff/name-32", "ef03f91e79ed4ac1a40e69d891a0063dbb5edd12c0d932cf55280ab42fc33965")
    , ("policy-ascending/name-empty", "3f679882562504f089b6e42aefc89c8fdbdd76ca0d0378ec0995a482c6a59baf")
    , ("policy-ascending/name-1", "93adee0e780b06e9ca93d3140b26cb77221bac98b5ae1ffc29a514048621edd6")
    , ("policy-ascending/name-32", "b8b928d181ac4c20ac9153df3633c99f2295b200d6453a52706b87647f0d9053")
    ]

goldenStateDatums :: Rows
goldenStateDatums =
    [ ("zero", "d8799f58200000000000000000000000000000000000000000000000000000000000000000ff")
    , ("ff", "d8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("ascending", "d8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ff")
    ]

goldenMintRedeemers :: Rows
goldenMintRedeemers =
    [ ("genesis/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("genesis/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("genesis/ascending#255/policy-zero", "d8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2018ffff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/ascending#255/policy-ff", "d8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2018ffff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("genesis/ascending#256/policy-zero", "d8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20190100ff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/ascending#256/policy-ff", "d8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20190100ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("genesis/zero#65535/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000019ffffff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/zero#65535/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000019ffffff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("genesis/ff#65535/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff19ffffff581c00000000000000000000000000000000000000000000000000000000ff")
    , ("genesis/ff#65535/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff19ffffff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("folded", "d87a80")
    ]

goldenFoldRedeemers :: Rows
goldenFoldRedeemers =
    [ ("no-change/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c0000000000000000000000000000000000000000000000000000000080ff")
    , ("register-no-proof-0-2000000/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("register-branch-1-1099511627776/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20011b00000100000000009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffffff")
    , ("register-three-steps-1-0/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("terminate-no-proof/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-leaf/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f209fd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("register-then-terminate/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-then-register/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("two-registers/zero#0/policy-zero", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2000079fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001089fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("no-change/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff80ff")
    , ("register-no-proof-0-2000000/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("register-branch-1-1099511627776/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20011b00000100000000009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffffff")
    , ("register-three-steps-1-0/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("terminate-no-proof/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-leaf/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f209fd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("register-then-terminate/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-then-register/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("two-registers/zero#0/policy-ff", "d8799fd8799f5820000000000000000000000000000000000000000000000000000000000000000000ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2000079fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001089fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("no-change/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c0000000000000000000000000000000000000000000000000000000080ff")
    , ("register-no-proof-0-2000000/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("register-branch-1-1099511627776/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20011b00000100000000009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffffff")
    , ("register-three-steps-1-0/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("terminate-no-proof/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-leaf/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f209fd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("register-then-terminate/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-then-register/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("two-registers/ff#1/policy-zero", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581c000000000000000000000000000000000000000000000000000000009fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2000079fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001089fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("no-change/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff80ff")
    , ("register-no-proof-0-2000000/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("register-branch-1-1099511627776/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20011b00000100000000009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffffff")
    , ("register-three-steps-1-0/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001009fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("terminate-no-proof/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-leaf/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f209fd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    , ("register-then-terminate/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffffff")
    , ("terminate-then-register/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd87a9fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2080ffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20001a001e848080ffffff")
    , ("two-registers/ff#1/policy-ff", "d8799fd8799f5820ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff01ff581cffffffffffffffffffffffffffffffffffffffffffffffffffffffff9fd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2000079fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffffffd8799fd8799f58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2003ff58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2001089fd8799f035f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f5840101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2fffffd87a9f02d8799f05430a0b0c58200102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20ffffd87b9f005820909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeaf58205a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5affffffffff")
    ]

goldenEmptyRoot :: Rows
goldenEmptyRoot =
    [ ("empty-root", "0000000000000000000000000000000000000000000000000000000000000000")
    , ("empty-root-length", "32")
    ]

goldenLeaves :: Rows
goldenLeaves =
    [ ("active-leaf", "01")
    , ("terminal-leaf", "02")
    ]

goldenRegistrationApprovals :: Rows
goldenRegistrationApprovals =
    [ ("policy-zero/name-empty key-1 key empty-constructor deposit-0", "788e0903ed43383e49c686352618b9a0046b7139e4d3eaf31b513f7b8d52c012")
    , ("policy-zero/name-empty key-1 key empty-constructor deposit-2^40", "67e073a1a8d31ffe3cce0c56e52979a212008589d9221e352fa6f7a9c32a1c9e")
    , ("policy-zero/name-empty key-1 key nested deposit-0", "6f04be94d94213275ac2bb467b221e58165cca610545da1d7fa2a2dd5ee4a5f3")
    , ("policy-zero/name-empty key-1 key nested deposit-2^40", "bd0ebd68b945b0d925115bfdf2b4ab1f19cc87a5c85561cbe844312dfb3e0a3a")
    , ("policy-zero/name-empty key-1 script empty-constructor deposit-0", "7f4fefb8f98f8643c3c278095de553b92b388c54c7e15239337c0e13f357bacf")
    , ("policy-zero/name-empty key-1 script empty-constructor deposit-2^40", "99954155141ac5186acafbcba86dafc083ba8ba14bb8bb84f740997390816a50")
    , ("policy-zero/name-empty key-1 script nested deposit-0", "ccb2d3816a47b518210979272b8f3c1660aba996ef130a56b7a042e71663f537")
    , ("policy-zero/name-empty key-1 script nested deposit-2^40", "c166fe40e93a3e2f67d494a24243102b569a85b47c239acab54aa4e308920498")
    , ("policy-zero/name-empty key-1 key+stake-key empty-constructor deposit-0", "a0568773f14ed23dc9b0d00f4acbad1f017e5c095f91dbfcaa16700b2f9d7b7e")
    , ("policy-zero/name-empty key-1 key+stake-key empty-constructor deposit-2^40", "4506d99ad30e4cedad7aef160ce529ce725bc0575c1037bf2f5f6bb466d07a7b")
    , ("policy-zero/name-empty key-1 key+stake-key nested deposit-0", "c9099df80f62a9c7de676b4fcbefa1bd6aae32c905821fea4e8fc8e96d696d76")
    , ("policy-zero/name-empty key-1 key+stake-key nested deposit-2^40", "0c63b033ed07f0d9ed3b3f4fa466217ae71fcf3d3bf90f86f1a0d999c0c3ce68")
    , ("policy-zero/name-empty key-1 script+stake-script empty-constructor deposit-0", "fbb8d401116ec2e11572f4900b4780d9c5e70f2926f2f824db8b8cdb9787c127")
    , ("policy-zero/name-empty key-1 script+stake-script empty-constructor deposit-2^40", "2d646209a176a35f79873a4ac53cae260c1f77825580ec92997c55f76694bc2b")
    , ("policy-zero/name-empty key-1 script+stake-script nested deposit-0", "43661e599c966a6b055ab6a94b4ecb5612adb624b90f236016aad1e0e6d2650c")
    , ("policy-zero/name-empty key-1 script+stake-script nested deposit-2^40", "073d0d1669fdcb1b5bb3f1a12746cbf7ea97bc82288c7099b56d4943f2296825")
    , ("policy-zero/name-empty key-32 key empty-constructor deposit-0", "765d970edd9505760c24da035bc43e1ef1493b64a345e404e4563d9afdf042f7")
    , ("policy-zero/name-empty key-32 key empty-constructor deposit-2^40", "5748601863b824a42056eee6c5985ed9dc4f5004cfacf77a284d8d863a4a4bbe")
    , ("policy-zero/name-empty key-32 key nested deposit-0", "3af0f6580fe2acc19ea00db06487bdbd2424865ba668e5bf0b3211c2916271ef")
    , ("policy-zero/name-empty key-32 key nested deposit-2^40", "d897ef09441388e9e6d488350201894efcbbb2f26c81bb267525feb1dae9b8c9")
    , ("policy-zero/name-empty key-32 script empty-constructor deposit-0", "c819b1fbfea0801dd0d2642647c23f964c6755fcab2638e59d5f9dcc1cf7986b")
    , ("policy-zero/name-empty key-32 script empty-constructor deposit-2^40", "dcf8ae08aedcabd18c15812f78f9aa4058ee82223303503f0624679e3c316d2e")
    , ("policy-zero/name-empty key-32 script nested deposit-0", "9b09b03ed58369d1283b1f7812a6900d4421b8661de52b321733413ff7cc5522")
    , ("policy-zero/name-empty key-32 script nested deposit-2^40", "11272058e187dcdb9e35943200c13a7daa38a2f3d19f5b94b7a9397da1c629f3")
    , ("policy-zero/name-empty key-32 key+stake-key empty-constructor deposit-0", "9f68209430b721f782450919f6a35b96bc4e857ef48d7cd027d89caa1b3ccd8b")
    , ("policy-zero/name-empty key-32 key+stake-key empty-constructor deposit-2^40", "06289e8abb776e107d2035104d1347c0f31853e098d8218b772c4924e4a3dced")
    , ("policy-zero/name-empty key-32 key+stake-key nested deposit-0", "0e38a2881ce0dca44c524633953803e142a735c8c419510f72753def3e962643")
    , ("policy-zero/name-empty key-32 key+stake-key nested deposit-2^40", "20bbe427ed7610f19b2b62d66a66b00a68003194617368b8390e6338778ff234")
    , ("policy-zero/name-empty key-32 script+stake-script empty-constructor deposit-0", "665799e70d5df21d85716424e6dfb170935bf18ea1eb013c06641f3db8b76b14")
    , ("policy-zero/name-empty key-32 script+stake-script empty-constructor deposit-2^40", "f57b9faae261dd652991e70f187d500efa1ad5de0776703b3c34ed7b3d32b504")
    , ("policy-zero/name-empty key-32 script+stake-script nested deposit-0", "1fc167c51ffd0005b03e595097277a8819807067ae9a3003cb5e50ba983635ab")
    , ("policy-zero/name-empty key-32 script+stake-script nested deposit-2^40", "80b82e3c839eb38c66e3880208f8014b4761a712754f0b81733f529ee3e3a5f7")
    , ("policy-zero/name-1 key-1 key empty-constructor deposit-0", "a890159a39fe387b0c617f4c6df6b7e8d3fb3cacb6d6a36b6dd12942e2dc9d2e")
    , ("policy-zero/name-1 key-1 key empty-constructor deposit-2^40", "bf985b4671c759dc28a5abe75e6d4009444ccf646972df6335653f84ba1838c0")
    , ("policy-zero/name-1 key-1 key nested deposit-0", "d9555e59b59043d196557d6ecd3b88c38cb617844bbfab94df3abffb106fada3")
    , ("policy-zero/name-1 key-1 key nested deposit-2^40", "9f0efcbd64ab35e4ba4f4486e8c22fe7337aa29b53a7abeeda71a6a3b04ca539")
    , ("policy-zero/name-1 key-1 script empty-constructor deposit-0", "ef23545913de3977b91d7725928340fc6becba99d115987407fe2844a626e929")
    , ("policy-zero/name-1 key-1 script empty-constructor deposit-2^40", "25783bca2c57f04c29bee6d88c7c9e13f6f6479e83b3c92512c02f92bac020c5")
    , ("policy-zero/name-1 key-1 script nested deposit-0", "618b9354ab03d2b39249fb7d6799f64206e90ea5b9f4c3579d7ed5e518ce5ecd")
    , ("policy-zero/name-1 key-1 script nested deposit-2^40", "f71130cb029d87787e08ca8b7a91a65f0011ca9be2c49acf58b5ddab6fffbd47")
    , ("policy-zero/name-1 key-1 key+stake-key empty-constructor deposit-0", "aa4010e2d70cc1418fc512ab3232e5c3b3e3a8284df2e1f6acdcf09bd31c184d")
    , ("policy-zero/name-1 key-1 key+stake-key empty-constructor deposit-2^40", "a320bfa5f582aed30e702d1374168c2364b429180f2dee2e7d22d65ae6b54f03")
    , ("policy-zero/name-1 key-1 key+stake-key nested deposit-0", "475477b7af4a1e0dad1242dece1833efb7fa5c75de93a2fecaf741f0462952d2")
    , ("policy-zero/name-1 key-1 key+stake-key nested deposit-2^40", "c9d52c73e478197dbb7a1aae991d5144e9976f029e5efa5c6fc1404fcad6d610")
    , ("policy-zero/name-1 key-1 script+stake-script empty-constructor deposit-0", "54b1b7d28cb3121cf9820af8d063958b8ad33ca098230bda1c27414f11a49c66")
    , ("policy-zero/name-1 key-1 script+stake-script empty-constructor deposit-2^40", "e62145cd192f0f89870588a888fa808fe313a691db66178b0909bcc6e05c3ad9")
    , ("policy-zero/name-1 key-1 script+stake-script nested deposit-0", "54a6dced0f862f866578a812e4ce6dfc616ee072c1623ae62f501cc53b9bbde7")
    , ("policy-zero/name-1 key-1 script+stake-script nested deposit-2^40", "caab620a2b96ff743c2fbfd7892ddb917d565b8df57aabb4f8e2a844d5d7384f")
    , ("policy-zero/name-1 key-32 key empty-constructor deposit-0", "af8247c0faff6c99672bd94f200e5a4295d2397b7565a1684f8a761de1aac503")
    , ("policy-zero/name-1 key-32 key empty-constructor deposit-2^40", "1b756b5c432befaf969a1749783732e005b192e1892732053a2c582a6e7f5c37")
    , ("policy-zero/name-1 key-32 key nested deposit-0", "27eb085def5373687536cbcfa26b5f1e3a3527769542a3f0581af1574c36cd84")
    , ("policy-zero/name-1 key-32 key nested deposit-2^40", "b857fdbbce0d7a42d613ef1840acce6d44a681b6c37c8f21aec62e4c7048f2b4")
    , ("policy-zero/name-1 key-32 script empty-constructor deposit-0", "0d22ce3438f6b31e39e49eba85d50d91898514fbef3349c7de65a57d8b4e7049")
    , ("policy-zero/name-1 key-32 script empty-constructor deposit-2^40", "8833b3df8e4bde2a569f2a0553899df5ec07af541c2c4aba0e01601549ee15de")
    , ("policy-zero/name-1 key-32 script nested deposit-0", "ddd1ec5c665f0213c89dc18b45a9b6f09b798a0a07570c98312291fa77cb2c00")
    , ("policy-zero/name-1 key-32 script nested deposit-2^40", "733b4c4572feec2cfd6c1126b66c979afbe6cb8f6fb02a6ef2083b9e8d94f35f")
    , ("policy-zero/name-1 key-32 key+stake-key empty-constructor deposit-0", "947fc0c0ef188475cc16becc622c4b495fa8a6483aa78551827424a8e86b495f")
    , ("policy-zero/name-1 key-32 key+stake-key empty-constructor deposit-2^40", "bbce3107fb63d80ce1dda87854cc98f1f5d1b6e7dc17d79e01ea8250d1dfad88")
    , ("policy-zero/name-1 key-32 key+stake-key nested deposit-0", "cde5794f3132eae2da47087114f6f151a465c8d9d27bf9934cfa4071f89984e0")
    , ("policy-zero/name-1 key-32 key+stake-key nested deposit-2^40", "5917f9e38a8ff9dd376a68be62e96634d930af6fc08c124e630a0f49050c3b61")
    , ("policy-zero/name-1 key-32 script+stake-script empty-constructor deposit-0", "b14d28300969c561ed21fef2c95cbe4a99fb926096051f0271ed8113347385f1")
    , ("policy-zero/name-1 key-32 script+stake-script empty-constructor deposit-2^40", "931b124285607df7b180b8cf3807f6ec1adda5fc32afa494bfa5c49f8802247b")
    , ("policy-zero/name-1 key-32 script+stake-script nested deposit-0", "6ceb6922dacdbe75007197e7d81e8ba55685a7761e95be508b415d798316a94f")
    , ("policy-zero/name-1 key-32 script+stake-script nested deposit-2^40", "903faf0bb7c0bf54a874142e2f565250a9fda1d3e5f47da71837fd87391be268")
    , ("policy-zero/name-32 key-1 key empty-constructor deposit-0", "190b0879fd0cc09eed5fa75b83a984cef5ae90648246f5eb723ff803978bc803")
    , ("policy-zero/name-32 key-1 key empty-constructor deposit-2^40", "ee634aed18f65f82dd15dabd4ea071710acacccd46839012f857f73cdd4ec8bb")
    , ("policy-zero/name-32 key-1 key nested deposit-0", "380f3ef4e4fe486e5dde740f895fb2a11b5495f17fbf631aab535e50cd6310a5")
    , ("policy-zero/name-32 key-1 key nested deposit-2^40", "c0771b2a80e4a1c311eb4419be9af0c6b0a10ff6957416e25794957a9a6f9cc4")
    , ("policy-zero/name-32 key-1 script empty-constructor deposit-0", "c3ec4857aa50b03204e2e12598bfcea80988ac71852db09e14e69870e521d925")
    , ("policy-zero/name-32 key-1 script empty-constructor deposit-2^40", "4d4c19b3cadcfbf9c65250ca4539ed7fb461a92718747dc2dc3e97d1aace4b70")
    , ("policy-zero/name-32 key-1 script nested deposit-0", "d99e126d6c021d17cab6cd09ea2f8da47506f60f9833e28ddcdb40cf21b4ff7f")
    , ("policy-zero/name-32 key-1 script nested deposit-2^40", "3499d24acbb627fbf52d3eb6779474e6cf5374c8089e28e2128064ad4db88676")
    , ("policy-zero/name-32 key-1 key+stake-key empty-constructor deposit-0", "ac8eff6776750f6cb57925deccc627224f08189775f76d5068a26601a85304c8")
    , ("policy-zero/name-32 key-1 key+stake-key empty-constructor deposit-2^40", "e4f0179ac0433aea1d5ddd926c4492660824f3fbceb11f79753457bce3101494")
    , ("policy-zero/name-32 key-1 key+stake-key nested deposit-0", "2646bc7af43683225a35e2f838cda78dd0870c5d06d3c508e1c1895b4e42e2e1")
    , ("policy-zero/name-32 key-1 key+stake-key nested deposit-2^40", "313ef4da14dd281c25c93f069b82e65c0a608f5cb0453e2c89c4c33a89923d81")
    , ("policy-zero/name-32 key-1 script+stake-script empty-constructor deposit-0", "5f57cb4061171bfeb829dcfb0c2e266bef167cca07b2f55ff293e800512ab6b6")
    , ("policy-zero/name-32 key-1 script+stake-script empty-constructor deposit-2^40", "8b0d4590869baa4ffda25e700f8dfcfd8c9a04066706dad4d865a6052baacae5")
    , ("policy-zero/name-32 key-1 script+stake-script nested deposit-0", "9cc7c9279df3ba69250f4dea8b2fdcc24c5d96009260b8354e4ed772001c8006")
    , ("policy-zero/name-32 key-1 script+stake-script nested deposit-2^40", "5e3fc8d34bc9a82b8c1b07c930eec8ba9c4c9376a20f9dc3ea603026ca7f128e")
    , ("policy-zero/name-32 key-32 key empty-constructor deposit-0", "3bf175b5c108184bbd65c5323d38a105062e727f05576cefe487ea4ca2471652")
    , ("policy-zero/name-32 key-32 key empty-constructor deposit-2^40", "6deda14131c01f5c331997a878fba195b21ab7d0fd670ceb1ff1b01c372934c6")
    , ("policy-zero/name-32 key-32 key nested deposit-0", "77bff92426ff2848702b9156b5776d2a912a15fc7544863fa83f754fbe4bf977")
    , ("policy-zero/name-32 key-32 key nested deposit-2^40", "fe0b8fa15cf921ed8d189eaff05470738ba6696f0a1dd1364a0015fc98501db6")
    , ("policy-zero/name-32 key-32 script empty-constructor deposit-0", "0d61f6c02bd8a3f820b2042b18d8f417f8865a35db6b8dedd1ee26d0da7fcc7a")
    , ("policy-zero/name-32 key-32 script empty-constructor deposit-2^40", "5040d1e7cf55e8c7fc43e8fa5765239ad1e6ffd3e088f89879edfc8f37b88500")
    , ("policy-zero/name-32 key-32 script nested deposit-0", "405157bd402a7a367678d10806ea951205239d0f6e9e58ffdd6409da16a1babe")
    , ("policy-zero/name-32 key-32 script nested deposit-2^40", "f0c6a76b681e226bc3e68fcdd8aa92c022ac2f6ba474e6cb89b08b907fb10136")
    , ("policy-zero/name-32 key-32 key+stake-key empty-constructor deposit-0", "ca142f54a89ce3478f46b342abef97fcba35f3d8922faaa7b268372f156f3ccc")
    , ("policy-zero/name-32 key-32 key+stake-key empty-constructor deposit-2^40", "3d4ec6bc0b9825d4ff1706704f1d10ad1b48e53a30f9afae253692a15847d79c")
    , ("policy-zero/name-32 key-32 key+stake-key nested deposit-0", "35b1b8148999e80f18d2ad7d3915430675f1fc550b785dc08209b20809bc9b5e")
    , ("policy-zero/name-32 key-32 key+stake-key nested deposit-2^40", "34fbe86d4f80faf44ca1ebf7ff20a3c3155865ad4756ceb040bd7574f612e78f")
    , ("policy-zero/name-32 key-32 script+stake-script empty-constructor deposit-0", "affcd0753c554998ec864860b147c585592826b6472a9ee67ba45dc8704372c0")
    , ("policy-zero/name-32 key-32 script+stake-script empty-constructor deposit-2^40", "d7c64b4fc254aebb3d5aba24332bf06cf59aed97b267231c0cf30445bef2d28f")
    , ("policy-zero/name-32 key-32 script+stake-script nested deposit-0", "59bc43153242e3a28d7a25f88c9652d54b54e12959ebecf13876911df894c87e")
    , ("policy-zero/name-32 key-32 script+stake-script nested deposit-2^40", "02057c301e602984dd58ffc3baaf0bf046343cbf7563c57869ec6a8c907510ab")
    ]

goldenTerminationApprovals :: Rows
goldenTerminationApprovals =
    [ ("policy-zero/name-empty key-1", "dacd73cef26a1d8083bc2974ba026d1d97c528c6bcd8d0a31a8f7fac50c2ef4a")
    , ("policy-zero/name-empty key-32", "8ed1d0727b8530812de4525c50e75617d6c02f025630571632ab023a65953f15")
    , ("policy-zero/name-1 key-1", "c5563964ba2049f8a13e7a12c503907b7ddbf4b3deab028ff1751e5b0fc209c0")
    , ("policy-zero/name-1 key-32", "ab504aba98b1ba1baf5efd96734140df927f9f4f7a02a5fdf913fa65f37d27ed")
    , ("policy-zero/name-32 key-1", "25ec84843e05ad47f63201d4c15752abf2ef75637bd9012b9eeafbc86d77fdce")
    , ("policy-zero/name-32 key-32", "21ba5884532e5f8119a72f2f4c572aa7c635a375457357efef8549f2518306fd")
    , ("policy-ff/name-empty key-1", "8ad57d5746baf301a97cebbb5e4ba80441ce46521aa3e41e6701266aaef2c179")
    , ("policy-ff/name-empty key-32", "74af55ba0b2c012e47e5eeb225b3249eb6afe4cbfc96ce5a46cc97aa8d43c092")
    , ("policy-ff/name-1 key-1", "3abced2f9169cdebc109ad1632400930ca3c096af24118f4af4ddfe8a5900a16")
    , ("policy-ff/name-1 key-32", "386350a84f3f5ad924c91451a55eadbe6277983185c5115aa645e3a4ce98bc16")
    , ("policy-ff/name-32 key-1", "fe4a1016705f8024f568472e284be5b82811e5e54da867cc030a8a2117a8f52b")
    , ("policy-ff/name-32 key-32", "179b3fbfdc92d11e75aa2767e4e361b79e6970a821d0c617487830680ded4492")
    , ("policy-ascending/name-empty key-1", "2857e9f6f9e73eebdcf528174303e75d22c672842062aa761ae3a58bece61d0f")
    , ("policy-ascending/name-empty key-32", "442459f00246891d73b56a411e54564db06f2a2fea3a661596c35de0c339bbc8")
    , ("policy-ascending/name-1 key-1", "68671169aa1bb116b8320f90e8d47d6941bde700a85dea5fe6c1861c3289b786")
    , ("policy-ascending/name-1 key-32", "b3b71ff7026efaa19fefb876771895d020c1ffc5460255d3ec47f9bd4cdddd94")
    , ("policy-ascending/name-32 key-1", "be2aa5c5b239c5294bfd7c4ee3041d7de8fb85b5f0b6d2b7502f50b5cce8aebb")
    , ("policy-ascending/name-32 key-32", "a618e52b965bbf5a670ab8b3b90d24e27ad950882299079b6d4a68d2b405f726")
    ]

goldenInitialDatumHashes :: Rows
goldenInitialDatumHashes =
    [ ("empty-constructor", "923918e403bf43c34b4ef6b48eb2ee04babed17320d8d1b9ff9ad086e86f44ec")
    , ("nested", "9e2c597769f6f851f7d546cbce836e04aaf0a48f1fcd1426d7864c27038b576d")
    , ("integer", "9e1199a988ba72ffd6e9c269cadb3b53b5f360ff99f112d9b2ee30c4d74ad88b")
    , ("negative", "ca695f3543876c961b97734fef4027a4fc45ca7cc6d5f796fc980915b17caadc")
    , ("bytes-empty", "39df024ac52722fe8ae4c1a8740e4c5624a38c3820e504a059aae8728421f8bd")
    , ("bytes-33", "b04c9d1fcc0e63a9de00206e90a2e9ca0cb21fa6a360ad50dc21dd4624c11197")
    , ("list", "41f9c6e7946f260f4ddd039a3b3fc8053ce3e73e69925a1fe619ef60758e9d1f")
    , ("constr-7", "5fcaabf78aa13b58e0654c13c810e53e15ec6e6358d730265055647e47d74efd")
    , ("map", "85c6753760f68507f81f40e45981926cf5b65f36ce1efd323b30538a3db277ed")
    ]

goldenInlineDatumsWritten :: Rows
goldenInlineDatumsWritten =
    [ ("integer", "8201d81842182a")
    , ("negative", "8201d8184126")
    , ("bytes-empty", "8201d8184140")
    , ("bytes-33", "8201d818582358210102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2021")
    , ("list", "8201d818479f0140d87980ff")
    , ("constr-7", "8201d81846d905009f05ff")
    , ("map", "8201d81847a2014161024162")
    ]

goldenInlineDatumsRead :: Rows
goldenInlineDatumsRead =
    [ ("inline/integer", "182a")
    , ("inline/negative", "26")
    , ("inline/bytes-empty", "40")
    , ("inline/bytes-33", "58210102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f2021")
    , ("inline/list", "9f0140d87980ff")
    , ("inline/constr-7", "d905009f05ff")
    , ("inline/map", "a2014161024162")
    , ("hash", "no-inline-datum")
    , ("none", "no-inline-datum")
    ]

goldenDataOfValues :: Rows
goldenDataOfValues =
    [ ("integer", "182a")
    , ("bytes", "450102030405")
    , ("integers", "9f010219012cff")
    , ("integer-as-ledger-data", "182a")
    , ("integers-as-ledger-data", "9f010219012cff")
    ]

goldenScriptHashesOfPrograms :: Rows
goldenScriptHashesOfPrograms =
    [ ("program-ascending", "25caccf5841909d140281db79edf8e4f554098839df0a394d2559e12")
    , ("program-ee", "15a96c9391eb45bc01a9fc0d8c3b460b73ef42e51e99ab17e7b6550c")
    ]

goldenScriptHashesOfScripts :: Rows
goldenScriptHashesOfScripts =
    [ ("program-ascending", "25caccf5841909d140281db79edf8e4f554098839df0a394d2559e12")
    , ("program-ee", "15a96c9391eb45bc01a9fc0d8c3b460b73ef42e51e99ab17e7b6550c")
    ]

goldenScriptHashBytes :: Rows
goldenScriptHashBytes =
    [ ("policy-zero", "00000000000000000000000000000000000000000000000000000000")
    , ("policy-ff", "ffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    , ("policy-ascending", "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    ]

goldenHex :: Rows
goldenHex =
    [ ("empty", "")
    , ("00", "00")
    , ("0f", "0f")
    , ("10", "10")
    , ("f0", "f0")
    , ("ff", "ff")
    , ("each-nibble-edge", "00010f10f0ff")
    , ("ascending-32", "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f20")
    ]

goldenStatePolicies :: Rows
goldenStatePolicies =
    [ ("world/testnet", "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a")
    , ("world/mainnet", "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a")
    ]

goldenStateAddresses :: Rows
goldenStateAddresses =
    [ ("world/testnet", "70f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a")
    , ("world/mainnet", "71f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a")
    ]

goldenRefusalHexes :: Rows
goldenRefusalHexes =
    [ ("empty expected-leading-zero", "|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("empty expected-ascending", "|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("00 expected-leading-zero", "00|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("00 expected-ascending", "00|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("00-01-0f expected-leading-zero", "00010f|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("00-01-0f expected-ascending", "00010f|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-two-leading-zeros expected-leading-zero", "0000030405060708090a0b0c0d0e0f101112131415161718191a1b1c|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-two-leading-zeros expected-ascending", "0000030405060708090a0b0c0d0e0f101112131415161718191a1b1c|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-ff expected-leading-zero", "ffffffffffffffffffffffffffffffffffffffffffffffffffffffff|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-ff expected-ascending", "ffffffffffffffffffffffffffffffffffffffffffffffffffffffff|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-ascending expected-leading-zero", "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("28-ascending expected-ascending", "0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("derives-none expected-leading-zero", "no such field|0002030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    , ("derives-none expected-ascending", "no such field|0102030405060708090a0b0c0d0e0f101112131415161718191a1b1c")
    ]
