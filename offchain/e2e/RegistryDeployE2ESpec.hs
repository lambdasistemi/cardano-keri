{- |
Module      : RegistryDeployE2ESpec
Description : The installed command creates a registry, and the library books and folds into it

The installed @ckeri@ runs @registry deploy@ on a protocol-11 devnet from an empty
directory with a funded wallet and the registry's terms. Then the library's builders
book one registration with the payer's wallet and fold it with another, reading only
the two files the command wrote, and the checkpoint is delivered with its deposit,
its active token and its initial datum.

The second example runs the same journey on a devnet with preprod's slot length and
block spacing and records the times of its transactions. Tool, not a guarantee: it
measures; nothing is asserted about how long a transaction takes, and it is not part
of the hosted run.
-}
module RegistryDeployE2ESpec (spec) where

import E2E.Registry.IdentifierStatus (identifierStatusJourney)
import System.Environment (lookupEnv)
import Test.Hspec

import CheckpointTxBuilder (
    DeployTiming (..),
    FoldKey (..),
    attestationCommandsJourney,
    attestedDeployJourney,
    registryBookingJourney,
    registryDeployJourney,
    registryExternalAdvanceJourney,
    registryExternalJourney,
    registryGroupJourney,
    registryPlainRefundJourney,
    registryStakeRefundJourney,
    spellingExportJourney,
    stagedFacadeDevnetStarted,
    walletMountGuardControl,
    walletMountJourney,
 )

spec :: Spec
spec = do
    describe "#351 ckeri registry deploy creates a registry the library books and folds into" $
        it
            "deploys from an empty directory with two files, books with the payer's wallet, folds with another wallet and delivers the checkpoint"
            -- The limit is for the whole run. Five measured runs took 225, 230, 228, 235 and 238 s; on 23 December 2026 it
            -- took 221 s run alone and more than 300 s on a loaded host.
            (stagedFacadeDevnetStarted True 600 (registryDeployJourney HostedTiming . Just))
    describe "#629 protected registry installation and handover" $
        it
            "deploys a joint-witness registry (its locator is read by Singular's reader and its configuration by KERI's decoder), books and folds a witnessed inception and advances its checkpoint through a full handover"
            (stagedFacadeDevnetStarted True 600 attestedDeployJourney)
    describe "#351 ckeri registry register and fold, then return a request after its deadline, through the installed command" $
        it
            "deploys, books the same identity twice with one wallet, folds the first with another and delivers the checkpoint, refuses the fold of the second booking, a key the registry already holds, refuses a third registration, refuses a return before the deadline, refuses a booking below the floor at the node's evaluation and accepts it at the floor, and after the deadline a third wallet returns the second booking: the refund address receives all but the tip and the returner keeps it; and two registrations that stopped part way, run again, send only what the chain lacks"
            (stagedFacadeDevnetStarted True 1_200 (registryBookingJourney FoldWithKeyFile))
    describe "#239 ckeri status and ckeri checkpoint give one status for an identifier" $
        it
            "asked at each step of one identifier's story: never registered before its booking and while it waits, checkpoint live once folded and advanced, checkpoint convicted once convicted and once its termination is booked, key terminal once that is folded; an identifier nothing was booked for stays never registered"
            (stagedFacadeDevnetStarted True 1_800 identifierStatusJourney)
    describe "#621 ckeri registry booking, fold and return through the external route: staged, inspected, signed offline, sent by Singular" $
        it
            "stages each command's bundle for the party's address with nothing sent, passes the pre-signing inspection and refuses its violated copies, signs from the party's vault offline, has Singular send it, and then finds the booking on the chain, the checkpoint delivered by the fold and the refund and tip of the return"
            (stagedFacadeDevnetStarted True 1_800 registryExternalJourney)
    describe "#621 ckeri registry advance through the external route: booked and folded, then the rotation staged, inspected, signed offline, sent by Singular" $
        it
            "stages the advance of a registered key for the payer's address with nothing sent, passes the pre-signing inspection, signs offline, has Singular send it, and finds the successor the rotation writes at the active token of the rotated key state"
            (stagedFacadeDevnetStarted True 1_800 registryExternalAdvanceJourney)
    describe "#769 a return to a refund address with a stake part, judged by the returner's wallet with the shipped rules" $
        it
            "returns a request to an address with a stake part: the shipped rules pass the return before it is signed, and the chain accepts it, paid at the whole address the booking named"
            (stagedFacadeDevnetStarted True 1_800 registryStakeRefundJourney)
    describe "#769 a return to a refund address without a stake part, judged the same way (the control)" $
        it
            "returns a request to an address without a stake part, losing the first window on purpose: the shipped rules judge both bundles, and the chain accepts the second, paid at the address the booking named"
            (stagedFacadeDevnetStarted True 1_800 registryPlainRefundJourney)
    describe "#740 ckeri wallet send, sign and submit, through the mount of the installed command" $ do
        it
            "pays from a vault with send alone, then writes a bundle with send --bundle, signs it from the vault with sign and sends it with submit, and finds each payment on the chain, the second under the identity the bundle names"
            (stagedFacadeDevnetStarted True 1_200 walletMountJourney)
        it
            "finds out, step by step, a program that routes send, sign or submit around its mount: the guard that proves each step of the example goes through the mount refuses each of the three routed around it, and passes ckeri itself"
            walletMountGuardControl
    describe "#706 ckeri registry register of an event over 1,024 bytes through chunk certificates, then fold, rotation and advance" $
        it
            "registers a 2-of-3 group of twelve witnesses (1,050 bytes) as two certificates, the premint and the booking, all signed offline, refuses an event over 2,048 bytes before any transaction, folds it, and advances the checkpoint by the group's rotation"
            (stagedFacadeDevnetStarted True 1_800 registryGroupJourney)
    describe "#731 ckeri attestation publish, mint, read and burn through the installed command" $
        it
            "publishes the policy as a reference script, mints the attestation of the replies of a registered identifier's twelve witnesses, reads it as naming the checkpoint's state, reads it as no longer naming it after the checkpoint advances, refuses a mint of the replies of the state before and a burn of a unit nobody holds with nothing spent, burns it and reads none, every spend signed offline and sent by Singular"
            (stagedFacadeDevnetStarted True 1_800 attestationCommandsJourney)
    describe "#553 ckeri registry fold signed with a wallet vault, through the installed command" $
        it
            "runs the registry journey with the folds signed from a vault made by the code of singular, the passphrase on descriptor 0, and refuses a vault the passphrase does not open with nothing spent"
            (stagedFacadeDevnetStarted True 1_200 (registryBookingJourney FoldWithVault))
    describe "#607 the signed exports of the spellings keripy admits, through the entry points of a controller" $
        it
            "books and folds six inceptions with the installed commands, reads each checkpoint from the node, submits the rotation of four exports with their signatures attached and reads the successor, refuses a second booking before the premint with nothing spent, books an inception whose threshold spells 700 denominator digits, and refuses one of 800 digits before the premint with nothing spent"
            (stagedFacadeDevnetStarted True 1_800 spellingExportJourney)
    describe "#351 measurement: the registry deploy journey at preprod's timing" $
        it
            "records the submit and settle times of the booking, the hash-proof premint and the fold"
            ( do
                -- the measurement runs when both conditions hold: protocol 11 on Singular's chain (the hash-proof premint, the booking and the fold; the merge of
                -- singular#827 and the synchronized move of the Singular inputs and the cabal pin set the first variable) and a shared launcher shown to forge
                -- blocks at one-second slots and coefficient 0.05 (the second variable, set only on that evidence)
                protocol11 <- lookupEnv "KERI_SINGULAR_PROTOCOL_11"
                forges <- lookupEnv "KERI_LAUNCHER_FORGES_AT_TIMING"
                if protocol11 == Just "1" && forges == Just "1"
                    then stagedFacadeDevnetStarted True 1_800 (registryDeployJourney PreprodTiming . Just)
                    else pendingWith "the measurement runs only when two environment variables are both 1: KERI_SINGULAR_PROTOCOL_11 (the measurement runs on protocol 11 of Singular's chain) and KERI_LAUNCHER_FORGES_AT_TIMING (set only on evidence that the launcher shared by node-clients and Singular forges blocks at one-second slots and active-slot coefficient 0.05; it forged none at that timing in the recorded runs, a defect that predates #621 with its cause not established); the runner e2e-registry-timing sets both to 0 today; the measurement is not part of the acceptance of #621"
            )
