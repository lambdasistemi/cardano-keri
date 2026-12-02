{-# LANGUAGE LambdaCase #-}

{- |
Module      : Cardano.KERI.Deployment.RegistryCommandLine
Description : The five registry commands' command line, read by Singular's own reader

ckeri is a registry binary in the sense of "Singular.CLI.FlagGroup": the arguments after @registry <verb>@ are not parsed by opt-env-conf. They go
through Singular's reading, composed as "Singular.CLI.Command" composes it for its own binary: the tracing strip, the flat reading over the
common valued flags and the flags the command owns, the provider reader and the write reader, with Singular's refusal type and texts. A refusal is
said as Singular's binary says it: @ckeri: <text>@, then the usage of the command and the @Try@ hint, from a ckeri 'Program' declared for Singular's
renderers, and the status is 2.

This is the first slice of the GREEN: the reading and the refusals; the five commands' settings are built from the result by their own modules.
-}
module Cardano.KERI.Deployment.RegistryCommandLine (
    Verb (..),
    verbName,
    RegistryLine (..),
    readRegistryLine,
    refusalLines,
    refusalOutcome,
    RegistrySettings (..),
    registrySettingsOf,
    ckeriProgram,
    ownFlags,
) where

import Cardano.KERI.Deployment.RegistryBookingCommand (RegistryAdvanceSettings (..), RegistryFoldSettings (..), RegistryRegisterSettings (..), RegistryReturnSettings (..))
import Cardano.KERI.Deployment.RegistryCommand (RegistryDeploySettings (..))
import Cardano.Ledger.Address (Addr (..))
import Cardano.Ledger.BaseTypes (Network (..))
import Control.Monad (forM_, unless)
import Data.Bifunctor (first)
import Data.List ((\\))
import Data.Maybe (fromMaybe, mapMaybe)
import Data.Text qualified as T
import Data.Version (makeVersion)
import Singular.CLI.Command (CLIError (..), refusalHint, renderCLIError)
import Singular.CLI.FlagGroup (
    Signer (..),
    commonFlagGroup,
    commonSwitches,
    parseFlagGroup,
    signerAddress,
    traceFlags,
    traceRequestFrom,
 )
import Singular.CLI.Options (
    Accepted (..),
    Flag,
    Leaf (..),
    Node (..),
    Program (..),
    Raw (..),
    Shape (..),
    hintLines,
    readLine,
    refusalAs,
    valued,
 )
import Singular.CLI.Trace (TraceRequest)
import Singular.Registry.ProviderSettings (ProviderSettings (..))
import System.Exit (ExitCode (..))
import Text.Read (readMaybe)

-- | The five commands this slice reads.
data Verb = Deploy | Register | Advance | Fold | Return
    deriving stock (Eq, Show, Enum, Bounded)

verbName :: Verb -> String
verbName = \case
    Deploy -> "deploy"
    Register -> "register"
    Advance -> "advance"
    Fold -> "fold"
    Return -> "return"

-- | What a registry command line reads to: the verb, the shared settings, and the flags the command owns, in the order given.
data RegistryLine = RegistryLine
    { lineVerb :: Verb
    , lineProvider :: ProviderSettings
    , lineSigner :: Signer
    , lineConfirmTimeout :: Maybe Int
    , lineTrace :: TraceRequest
    -- ^ the tracing the line asked for, validated
    , lineFlags :: [(String, Maybe String)]
    -- ^ every flag the command line carried, tracing flags removed
    }
    deriving stock (Show)

{- | The flags a command owns beyond the common group: its ckeri-owned extras. The common group's flags the command takes (the signer and the provider
flags, and those of the common group it reads under its own meaning) are in 'commonFlagGroup'.
-}
ownFlags :: Verb -> [String]
ownFlags = \case
    Deploy ->
        [ "--release-identity-out"
        , "--reference-record-out"
        , "--registration-cost"
        , "--minimum-tip"
        , "--booking-width"
        , "--minimum-ada"
        , "--reference-lovelace"
        ]
    Register -> ["--release-identity", "--reference-record", "--kli-export"]
    Advance -> ["--release-identity", "--reference-record", "--aid", "--rotation-export"]
    Fold -> ["--release-identity", "--reference-record", "--pending"]
    Return -> ["--release-identity", "--reference-record"]

-- | Every valued flag any of the five commands owns.
allOwn :: [String]
allOwn = foldr (\v acc -> acc <> (ownFlags v \\ acc)) [] [minBound .. maxBound]

{- | The flags of the common group a command takes under Singular's meaning (the signer and the provider) or its own: the others are refused by
name, as Singular's binary refuses a flag the command does not accept.
-}
commonTaken :: Verb -> [String]
commonTaken verb =
    [ "--wallet-skey"
    , "--wallet-address"
    , "--bundle"
    , "--vault"
    , "--passphrase-fd"
    , "--koios-url"
    , "--koios-token-file"
    , "--network-time"
    , "--network-magic"
    , "--confirm-timeout"
    , "--blueprint"
    ]
        <> case verb of
            Deploy -> ["--process-time"]
            Register -> ["--deposit"]
            Return -> ["--request"]
            _ -> []

{- | Read the arguments after @registry <verb>@ through Singular's reading, or say why not. The words are the command path; the flags are read over the
common group and the flags the five commands own.
-}
readRegistryLine :: [String] -> Either CLIError RegistryLine
readRegistryLine args = do
    -- Singular's packaged order (Command.parseInvocationFrom): the raw reading first (an unknown flag is refused before a tracing value is judged), then
    -- the tracing values, then the command. The order for an unknown flag beside an invalid tracing value is the packaged Singular's.
    Raw ws flags <-
        first (refusalAs RemovedSetting BadValue "ckeri") $
            readLine
                Accepted
                    { acceptedValued = commonFlagGroup <> allOwn <> traceFlags
                    , acceptedEarly = []
                    , acceptedSwitches = commonSwitches
                    }
                args
    tracing <- traceRequestFrom BadValue [(name, v) | (name, Just v) <- flags, name `elem` traceFlags]
    verb <- case ws of
        ["registry", "deploy"] -> Right Deploy
        ["registry", "register"] -> Right Register
        ["registry", "advance"] -> Right Advance
        ["registry", "fold"] -> Right Fold
        ["registry", "return"] -> Right Return
        _ -> Left (UnknownCommand ws)
    let handed = [(name, v) | (name, v) <- flags, name `notElem` traceFlags]
    let accepted = commonTaken verb <> ownFlags verb <> commonSwitches
    forM_ handed $ \(flag, _) ->
        unless (flag `elem` accepted) $
            Left (BadValue flag ("is not accepted by registry " <> verbName verb))
    line <-
        parseFlagGroup
            MissingFlag
            BadValue
            UnsafeSettings
            (\provider signer confirm -> RegistryLine verb provider signer confirm tracing handed)
            handed
    refuseMainNetworkExternal line

-- | What a refused line ends with: the exit status of the class Singular gives a refused command line, and the lines printed.
refusalOutcome :: [String] -> CLIError -> (ExitCode, [String])
refusalOutcome args err = (ExitFailure 2, refusalLines args err)

-- | A refusal as Singular's binary prints it: the text behind the program name, then the hints the command line earns.
refusalLines :: [String] -> CLIError -> [String]
refusalLines args err =
    ("ckeri: " <> renderCLIError err) : refusalHint err <> hintLines ckeriProgram args

{- | ckeri's registry commands, declared for Singular's renderers: the name, the group and the five commands with the settings they take, so a
refused command line shows the usage of its command and where its help is.
-}
ckeriProgram :: Program
ckeriProgram =
    Program
        { programName = "ckeri"
        , programSummary = "Register and rotate KERI identities on Cardano."
        , programVersion = makeVersion [0, 4, 0]
        , programNodes = [Group "registry" "Create and use a registry of KERI identities" [] (map leaf [minBound .. maxBound])]
        , programFooter = []
        }
  where
    leaf verb =
        Runs
            Leaf
                { leafName = verbName verb
                , leafSummary = summary verb
                , leafDescription = []
                , leafShape = Each (signerShape : providerShape <> map (Needs . own) (take 1 (ownFlags verb)))
                , leafWord = Nothing
                , leafEnvironment = []
                , leafExamples = []
                , leafNotes = []
                }
    summary = \case
        Deploy -> "Create a fresh registry"
        Register -> "Book a registration"
        Advance -> "Advance a live checkpoint"
        Fold -> "Fold booked registrations, from public history"
        Return -> "Return a booked request after its deadline"
    own :: String -> Flag
    own name = valued name "VALUE" ""
    signerShape =
        OneOf
            [ Needs (valued "--wallet-skey" "FILE" "The payment signing key")
            , Needs (valued "--vault" "FILE" "The wallet vault that signs")
            , Each [Needs (valued "--wallet-address" "ADDRESS" "The external signer's address"), Needs (valued "--bundle" "FILE" "Where the unsigned bundle is written")]
            ]
    providerShape =
        [ Needs (valued "--koios-url" "URL" "The Koios-compatible provider")
        , Needs (valued "--network-magic" "N" "The network magic")
        ]

{- | An external signer's address must belong to a test network, as the mainnet magic is refused by the shared reader: the refusal comes right after
the reader returns the external signer, before any provider read, build or write, in the reader's class and words. Key-file and vault routes derive
their address from the wallet and have nothing to check.
-}
refuseMainNetworkExternal :: RegistryLine -> Either CLIError RegistryLine
refuseMainNetworkExternal line = case lineSigner line of
    SignerExternal address _ -> case signerAddress address of
        Right (Addr Mainnet _ _) ->
            Left
                ( BadValue
                    "--wallet-address"
                    ( T.unpack address
                        <> " is a main-network address, but --network-magic "
                        <> show (providerMagic (lineProvider line))
                        <> " names a test network"
                    )
                )
        _ -> Right line
    _ -> Right line

-- | The settings of the command a line names: the five commands' own records, each with the signer and provider the reader gave.
data RegistrySettings
    = DeploySettingsOf !RegistryDeploySettings
    | RegisterSettingsOf !RegistryRegisterSettings
    | AdvanceSettingsOf !RegistryAdvanceSettings
    | FoldSettingsOf !RegistryFoldSettings
    | ReturnSettingsOf !RegistryReturnSettings
    deriving stock (Show, Eq)

{- | The command's settings from the line the shared reader read: its own flags are looked up by name, a required one that is
missing is refused as the reader refuses a missing flag, and a number that is not one is refused naming the flag.
-}
registrySettingsOf :: RegistryLine -> Either CLIError RegistrySettings
registrySettingsOf line = case lineVerb line of
    Deploy ->
        fmap DeploySettingsOf $
            RegistryDeploySettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineSigner line)
                <*> pure (lineConfirmTimeout line)
                <*> optionalInteger "--reference-lovelace"
                <*> pure (withDefault "release-identity.json" (value "--release-identity-out"))
                <*> pure (withDefault "reference-outputs.json" (value "--reference-record-out"))
                <*> requiredInteger "--registration-cost"
                <*> requiredInteger "--minimum-tip"
                <*> requiredInteger "--process-time"
                <*> requiredInteger "--booking-width"
                <*> requiredInteger "--minimum-ada"
    Register ->
        fmap RegisterSettingsOf $
            RegistryRegisterSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineSigner line)
                <*> pure (lineConfirmTimeout line)
                <*> required "--release-identity"
                <*> required "--reference-record"
                <*> required "--kli-export"
                <*> optionalInteger "--deposit"
    Advance ->
        fmap AdvanceSettingsOf $
            RegistryAdvanceSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineSigner line)
                <*> pure (lineConfirmTimeout line)
                <*> required "--release-identity"
                <*> required "--reference-record"
                <*> fmap T.pack (required "--aid")
                <*> required "--rotation-export"
    Fold ->
        fmap FoldSettingsOf $
            RegistryFoldSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineSigner line)
                <*> pure (lineConfirmTimeout line)
                <*> required "--release-identity"
                <*> required "--reference-record"
                <*> pure (map T.pack (mapMaybe (\(name, v) -> if name == "--pending" then v else Nothing) (lineFlags line)))
    Return ->
        fmap ReturnSettingsOf $
            RegistryReturnSettings
                <$> required "--blueprint"
                <*> pure (lineProvider line)
                <*> pure (lineSigner line)
                <*> pure (lineConfirmTimeout line)
                <*> required "--release-identity"
                <*> required "--reference-record"
                <*> fmap T.pack (required "--request")
  where
    value name = lookup name (lineFlags line) >>= id
    required name = maybe (Left (MissingFlag name)) Right (value name)
    withDefault fallback = fromMaybe fallback
    optionalInteger name = case value name of
        Nothing -> Right Nothing
        Just text -> maybe (Left (BadValue name "is not a non-negative integer")) (Right . Just) (nonNegative text)
    requiredInteger name = required name >>= maybe (Left (BadValue name "is not a non-negative integer")) Right . nonNegative
    nonNegative text = case readMaybe text :: Maybe Integer of
        Just n | n >= 0 -> Just n
        _ -> Nothing
