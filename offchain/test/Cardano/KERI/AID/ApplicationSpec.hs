{-# LANGUAGE OverloadedStrings #-}

{- |
Module      : Cardano.KERI.AID.ApplicationSpec
Description : the names and records of the application agree with the Lean vectors

Every expected value comes from @lean/application-vectors.json@ or from the
layout of the Aiken types, never from the code under test: the token names are
the hashes of the Lean preimages, the state policy is the one the pinned
compiler computes for the application of the vectors, and the datum bytes are
written out from the field order of the Aiken records.
-}
module Cardano.KERI.AID.ApplicationSpec (spec) where

import Cardano.KERI.AID.Application
import Cardano.KERI.AID.Checkpoint.Datum (blake2b_256)
import Cardano.KERI.AID.Migration.Types (canonicalCborData)
import Codec.Serialise (deserialise)
import Data.ByteArray.Encoding (Base (Base16), convertFromBase, convertToBase)
import Data.ByteString (ByteString)
import Data.ByteString qualified as BS
import Data.ByteString.Lazy qualified as BSL
import Data.Containers.ListUtils (nubOrd)
import PlutusCore.Data (Data (..))
import Test.Hspec (Spec, describe, it, shouldBe, shouldNotBe, shouldSatisfy)

-- | Bytes from base 16 text.
unhex :: ByteString -> ByteString
unhex = either error id . convertFromBase Base16

hexOf :: ByteString -> ByteString
hexOf = convertToBase Base16

-- | The Data a Lean vector carries as canonical CBOR.
dataOfVector :: ByteString -> Data
dataOfVector = deserialise . BSL.fromStrict . unhex

-- | The registry of the Lean vectors: the abstract state policy and the registry's name.
vectorRegistry :: RegistryIdentity
vectorRegistry =
    RegistryIdentity
        { registryStatePolicy = unhex "70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d9dee3e8edf2f7"
        , registryName = unhex "7b8197b34cbeeb160d47930d62be410a0e9f0f60ff95f3109afffd0c7982e3e4"
        }

-- | The seed of the vectors' registry.
vectorSeed :: OutputReference
vectorSeed =
    OutputReference
        { outputTransactionId = unhex "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
        , outputIndex = 0
        }

-- | The application policy of the vectors' registry: KERI's application in the Lean scenario.
vectorApplication :: ByteString
vectorApplication = unhex "282d32373c41464b50555a5f64696e73787d82878c91969ba0a5aaaf"

-- | The checkpoint address the approvals commit: a script credential with no stake credential.
vectorHoldingAddress :: PlutusAddress
vectorHoldingAddress =
    unstakedAddress (ScriptCredential (unhex "bcc1c6cbd0d5dadfe4e9eef3f8fd02070c11161b20252a2f34393e43"))

-- | An approval vector: its name, key, datum, deposit, datum hash and approval name.
data ApprovalVector = ApprovalVector
    { avName :: String
    , avKey :: ByteString
    , avDatum :: ByteString
    , avDeposit :: Integer
    , avDatumHash :: ByteString
    , avApproval :: ByteString
    }

approvalVectors :: [ApprovalVector]
approvalVectors =
    [ ApprovalVector
        { avName = "approval"
        , avKey = unhex "454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550"
        , avDatum = "d87a9fd8799f582c454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c47687235500000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff"
        , avDeposit = 15
        , avDatumHash = unhex "0600c5de826967d04aef7aa9d986b5dc8be700398efb7239480083b399048c6e"
        , avApproval = unhex "1ba56cda311fa61aff3101d3e1229e2edea3eb072bb2a35b055118dd516602ad"
        }
    , ApprovalVector
        { avName = "approval-other-deposit"
        , avKey = unhex "454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550"
        , avDatum = "d87a9fd8799f582c454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c47687235500000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff"
        , avDeposit = 16
        , avDatumHash = unhex "0600c5de826967d04aef7aa9d986b5dc8be700398efb7239480083b399048c6e"
        , avApproval = unhex "aa757443d483788323296d71dd8f36483b2aa6f43498cfb0f95923e41478437a"
        }
    , ApprovalVector
        { avName = "approval-other-aid"
        , avKey = unhex "4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f"
        , avDatum = "d87a9fd8799f582c4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f0000d87980d879800a581d604d52575c61666b70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d87980d8799f9f58201f262d343b424950575e656c737a81888f969da4abb2b9c0c7ced5dce3eaf1f8ffd8799f01ff9f58203e454c535a61686f767d848b9299a0a7aeb5bcc3cad1d8dfe6edf4fb02091017ffd8799f01ff8000ffffff"
        , avDeposit = 15
        , avDatumHash = unhex "64663b92795e9684fc729721f4c59913a1d75aaadd71c8c5ddaf7f191b932ae1"
        , avApproval = unhex "d784269d9066e0c9da1ea4f892ed69f8348a827b12174476d13554acbaba8a65"
        }
    ]

spec :: Spec
spec = describe "KERI's application on the public registry" $ do
    describe "token names agree with the Lean preimages" $ do
        it "the state token is named from the seed and the application" $
            stateTokenName vectorSeed vectorApplication `shouldBe` registryName vectorRegistry
        it "another application opens another state token from the same seed" $
            stateTokenName vectorSeed (BS.replicate 28 0x09) `shouldNotBe` registryName vectorRegistry
        it "the configuration token is named from the registry" $
            configurationTokenName vectorRegistry
                `shouldBe` unhex "eb090298115d144145c6d09adc3e4f0d2ee70453c16a460d166b0e1d7f8ff4ce"
        mapM_
            ( \v ->
                it ("the approval of the vector " <> avName v) $ do
                    let datum = dataOfVector (avDatum v)
                    initialDatumHash datum `shouldBe` avDatumHash v
                    registrationApprovalName
                        vectorRegistry
                        (avKey v)
                        vectorHoldingAddress
                        datum
                        (avDeposit v)
                        `shouldBe` avApproval v
            )
            approvalVectors
        it "a registry's active token is named by the registry and the key" $
            map (activeTokenName vectorRegistry . avKey) approvalVectors
                `shouldSatisfy` \names ->
                    length (nubOrd names) == 2
        it "the active token of a key is another asset than the registry's own" $
            activeTokenName vectorRegistry (BS.replicate 44 0x45)
                `shouldNotBe` registryName vectorRegistry
    describe "the state script of the release" $ do
        it "is one constant: the hash of Singular's parameterless state script" $
            hexOf stateScriptHash
                `shouldBe` "f2eda709c815f04752ac946de58c53fe40801a34cfff99c6614b687a"
        it "the locator is named from the registry, as a role of its own (preimage constructor 5)" $ do
            locatorTokenName vectorRegistry
                `shouldBe` blake2b_256 (canonicalCborData (Constr 5 [registryIdentityData vectorRegistry]))
            locatorTokenName vectorRegistry `shouldNotBe` registryName vectorRegistry
            locatorTokenName vectorRegistry `shouldNotBe` configurationTokenName vectorRegistry
        it "the locator datum is constructor 1: the seed and the application" $
            locatorDatumData vectorSeed vectorApplication
                `shouldBe` Constr 1 [Constr 0 [B (outputTransactionId vectorSeed), I 0], B vectorApplication]
    describe "the records of the application address" $ do
        it "the configuration record is constructor 0: parameters, then the checkpoint credential" $
            hexOf
                ( canonicalCborData
                    ( heldDatumData
                        ( Configuration
                            (ApplicationParameters 2 1 5 1)
                            (ScriptCredential (BS.replicate 28 0xab))
                        )
                    )
                )
                `shouldBe` "d8799fd8799f0201050001ffd87a9f581cababababababababababababababababababababababababababababffff"
        it "a request is constructor 1 holding the registration" $
            hexOf
                ( canonicalCborData
                    ( heldDatumData
                        ( Registration
                            RegistrationData
                                { requestRegistry = RegistryIdentity (BS.replicate 28 1) (BS.replicate 32 2)
                                , requestKey = "key"
                                , requestController = BS.replicate 28 3
                                , requestRefundAddress = unstakedAddress (KeyCredential (BS.replicate 28 4))
                                , requestHoldingAddress = unstakedAddress (ScriptCredential (BS.replicate 28 5))
                                , requestInitialDatum = I 7
                                , requestDeposit = 15
                                , requestBookedAt = 10
                                , requestProcessDeadline = 20
                                , requestReclaimEnd = 20
                                }
                        )
                    )
                )
                `shouldBe` "d87a9fd8799fd8799f581c0101010101010101010101010101010101010101010101010101010158200202020202020202020202020202020202020202020202020202020202020202ff436b6579581c03030303030303030303030303030303030303030303030303030303d8799fd8799f581c04040404040404040404040404040404040404040404040404040404ffd87a80ffd8799fd87a9f581c05050505050505050505050505050505050505050505050505050505ffd87a80ff070f0a1414ffff"
    describe "the operations" $ do
        it "the mint redeemer numbers the creation of a configuration 0 (the seed and the index: no registry) and a booking 1" $ do
            actionData (BookRegistration 3) `shouldBe` Constr 1 [I 3]
            actionData (CreateConfiguration vectorSeed 2)
                `shouldBe` Constr 0 [Constr 0 [B (outputTransactionId vectorSeed), I 0], I 2]
        it "the spend redeemer numbers the fold 0 and the return 1" $ do
            spendActionData (FoldRegistration 0) `shouldBe` Constr 0 [I 0]
            spendActionData ReturnRegistration `shouldBe` Constr 1 []
    describe "the termination of an identity" $ do
        mapM_
            ( \(name, key, preimage, approval) ->
                it ("the approval of the Lean vector " <> name) $ do
                    terminationApprovalName vectorRegistry (unhex key) `shouldBe` unhex approval
                    canonicalCborData
                        (Constr 4 [registryIdentityData vectorRegistry, B (unhex key)])
                        `shouldBe` unhex preimage
            )
            terminationApprovalVectors
        it "the approval of a key names its registry and its key" $ do
            let key = BS.replicate 44 0x45
            terminationApprovalName vectorRegistry key
                `shouldNotBe` terminationApprovalName vectorRegistry (BS.replicate 44 0x46)
            terminationApprovalName vectorRegistry key
                `shouldNotBe` terminationApprovalName vectorRegistry{registryName = BS.replicate 32 0} key
        it "the mint redeemer numbers the termination booking 2, after the creation 0 and the booking 1" $
            actionData (BookTermination vectorSeed 1 vectorRegistry "key")
                `shouldBe` Constr
                    2
                    [ Constr 0 [B (outputTransactionId vectorSeed), I 0]
                    , I 1
                    , Constr 0 [B (registryStatePolicy vectorRegistry), B (registryName vectorRegistry)]
                    , B "key"
                    ]
        it "the spend redeemer numbers the termination fold 2, after the fold 0 and the return 1" $
            spendActionData (FoldTermination vectorRegistry "key")
                `shouldBe` Constr
                    2
                    [ Constr 0 [B (registryStatePolicy vectorRegistry), B (registryName vectorRegistry)]
                    , B "key"
                    ]
        it "the registry's change numbers the termination 1, after the registration 0" $
            stateSpendData vectorSeed vectorApplication [Terminate vectorSeed "key" [I 9]]
                `shouldBe` Constr
                    0
                    [ Constr 0 [B (outputTransactionId vectorSeed), I 0]
                    , B vectorApplication
                    , List [Constr 1 [Constr 0 [B (outputTransactionId vectorSeed), I 0], B "key", List [I 9]]]
                    ]
        it "the terminal leaf is not the active one" $
            terminalLeaf `shouldNotBe` activeLeaf

-- | The termination approvals of @lean/application-vectors.json@: name, key, preimage, approval name.
terminationApprovalVectors :: [(String, ByteString, ByteString, ByteString)]
terminationApprovalVectors =
    [
        ( "termination-approval"
        , "454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550"
        , "d87d9fd8799f581c70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d9dee3e8edf2f758207b8197b34cbeeb160d47930d62be410a0e9f0f60ff95f3109afffd0c7982e3e4ff582c454d4d6351746f714f6b41434c767973774a54465855516d52625a68577434414c6a6a68587a4c4768723550ff"
        , "eafbebaa935de3fdd978786f4ce55ffc3c593342f16e39e5e4893ad2d139fc2f"
        )
    ,
        ( "termination-approval-other-aid"
        , "4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776f"
        , "d87d9fd8799f581c70757a7f84898e93989da2a7acb1b6bbc0c5cacfd4d9dee3e8edf2f758207b8197b34cbeeb160d47930d62be410a0e9f0f60ff95f3109afffd0c7982e3e4ff582c4545426a795463564847555a4872523178337775784f7862727a48305f63476641594a4a51484d453350776fff"
        , "e9463c39701acca85057428cb7cbec689f51e016dcc29fd1ff0c761a032462fb"
        )
    ]
