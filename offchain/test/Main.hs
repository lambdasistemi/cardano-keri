module Main (main) where

import Cardano.KERI.AID.ApplicationSpec qualified as ApplicationSpec
import Cardano.KERI.AID.Blake3.CheckpointSpec qualified as CheckpointSpec
import Cardano.KERI.AID.Blake3.ChunksSpec qualified as ChunksSpec
import Cardano.KERI.AID.CESRSpec qualified as CESRSpec
import Cardano.KERI.AID.Cage.MpfProofMirrorSpec qualified as MpfProofMirrorSpec
import Cardano.KERI.AID.Cage.SignSpec qualified as SignSpec
import Cardano.KERI.AID.Cage.TypesSpec qualified as TypesSpec
import Cardano.KERI.AID.Checkpoint.AdvanceFixturesSpec qualified as AdvanceFixturesSpec
import Cardano.KERI.AID.Checkpoint.AdvanceSpec qualified as AdvanceSpec
import Cardano.KERI.AID.Checkpoint.AttestationVectorsSpec qualified as AttestationVectorsSpec
import Cardano.KERI.AID.Checkpoint.BountyCommitmentSpec qualified as BountyCommitmentSpec
import Cardano.KERI.AID.Checkpoint.DatumSpec qualified as DatumSpec
import Cardano.KERI.AID.Checkpoint.DatumV2Spec qualified as DatumV2Spec
import Cardano.KERI.AID.Checkpoint.DeployedGenerationSpec qualified as DeployedGenerationSpec
import Cardano.KERI.AID.Checkpoint.DepositSpec qualified as DepositSpec
import Cardano.KERI.AID.Checkpoint.EnforcementSpec qualified as EnforcementSpec
import Cardano.KERI.AID.Checkpoint.EntitlementSpec qualified as EntitlementSpec
import Cardano.KERI.AID.Checkpoint.EventBoundSpec qualified as EventBoundSpec
import Cardano.KERI.AID.Checkpoint.EventDecoderCountsSpec qualified as EventDecoderCountsSpec
import Cardano.KERI.AID.Checkpoint.FreezeBondSpec qualified as FreezeBondSpec
import Cardano.KERI.AID.Checkpoint.FreezeSpec qualified as FreezeSpec
import Cardano.KERI.AID.Checkpoint.FutureDeclarationSpec qualified as FutureDeclarationSpec
import Cardano.KERI.AID.Checkpoint.InceptionPrefixSpec qualified as InceptionPrefixSpec
import Cardano.KERI.AID.Checkpoint.InvBindAdversarialSpec qualified as InvBindAdversarialSpec
import Cardano.KERI.AID.Checkpoint.InvBindFrozenGrammarSpec qualified as InvBindFrozenGrammarSpec
import Cardano.KERI.AID.Checkpoint.InvBindGrammarSpec qualified as InvBindGrammarSpec
import Cardano.KERI.AID.Checkpoint.InvBindPrefixSpec qualified as InvBindPrefixSpec
import Cardano.KERI.AID.Checkpoint.InvBindSpec qualified as InvBindSpec
import Cardano.KERI.AID.Checkpoint.InvBindTopStringsSpec qualified as InvBindTopStringsSpec
import Cardano.KERI.AID.Checkpoint.Keri68OracleSpec qualified as Keri68OracleSpec
import Cardano.KERI.AID.Checkpoint.MessageSpec qualified as MessageSpec
import Cardano.KERI.AID.Checkpoint.NineFieldDatumSpec qualified as NineFieldDatumSpec
import Cardano.KERI.AID.Checkpoint.RegistrationFixturesSpec qualified as RegistrationFixturesSpec
import Cardano.KERI.AID.Checkpoint.RegistrationSpec qualified as RegistrationSpec
import Cardano.KERI.AID.Checkpoint.ThresholdSpec qualified as ThresholdSpec
import Cardano.KERI.AID.Checkpoint.ThresholdSpellingSpec qualified as ThresholdSpellingSpec
import Cardano.KERI.AID.Checkpoint.TopUpSpec qualified as TopUpSpec
import Cardano.KERI.AID.Checkpoint.ValueSpec qualified as ValueSpec
import Cardano.KERI.AID.Checkpoint.WireSpec qualified as WireSpec
import Cardano.KERI.AID.ConsumerClausesSpec qualified as ConsumerClausesSpec
import Cardano.KERI.AID.ConsumerVectorsSpec qualified as ConsumerVectorsSpec
import Cardano.KERI.AID.Ed25519Spec qualified as Ed25519Spec
import Cardano.KERI.AID.FoldGuardSpec qualified as FoldGuardSpec
import Cardano.KERI.AID.Freshness.MintVectorsSpec qualified as FreshnessMintVectorsSpec
import Cardano.KERI.AID.Freshness.ReplySpec qualified as FreshnessReplySpec
import Cardano.KERI.AID.Freshness.StoriesSpec qualified as FreshnessStoriesSpec
import Cardano.KERI.AID.Freshness.VectorsSpec qualified as FreshnessVectorsSpec
import Cardano.KERI.AID.Migration.TypesSpec qualified as MigrationTypesSpec
import Cardano.KERI.AID.ReaderStatusSpec qualified as ReaderStatusSpec
import Cardano.KERI.AID.ReleaseSpec qualified as ReleaseSpec
import Cardano.KERI.AID.RequestShapeSpec qualified as RequestShapeSpec
import Cardano.KERI.AID.SuspensionDatumSpec qualified as SuspensionDatumSpec
import Cardano.KERI.ChainQuery.ReleaseIdentitySpec qualified as ReleaseIdentitySpec
import KERI.EventLog.IndexedSignaturesSpec qualified as IndexedSignaturesSpec
import Test.Hspec (hspec)

main :: IO ()
main = hspec $ do
    ApplicationSpec.spec
    FoldGuardSpec.spec
    CheckpointSpec.spec
    Ed25519Spec.spec
    CESRSpec.spec
    TypesSpec.spec
    MpfProofMirrorSpec.spec
    SignSpec.spec
    ThresholdSpec.spec
    FutureDeclarationSpec.spec
    AdvanceFixturesSpec.spec
    AdvanceSpec.spec
    InvBindAdversarialSpec.spec
    InvBindGrammarSpec.spec
    ThresholdSpellingSpec.spec
    DatumSpec.spec
    DatumV2Spec.spec
    DeployedGenerationSpec.spec
    NineFieldDatumSpec.spec
    MessageSpec.spec
    Keri68OracleSpec.spec
    EnforcementSpec.spec
    InceptionPrefixSpec.spec
    InvBindFrozenGrammarSpec.spec
    InvBindPrefixSpec.spec
    InvBindSpec.spec
    EventDecoderCountsSpec.spec
    EventBoundSpec.spec
    ChunksSpec.spec
    InvBindTopStringsSpec.spec
    FreezeBondSpec.spec
    FreezeSpec.spec
    TopUpSpec.spec
    DepositSpec.spec
    BountyCommitmentSpec.spec
    EntitlementSpec.spec
    RegistrationFixturesSpec.spec
    RegistrationSpec.spec
    ValueSpec.spec
    WireSpec.spec
    AttestationVectorsSpec.spec
    ConsumerVectorsSpec.spec
    SuspensionDatumSpec.spec
    FreshnessVectorsSpec.spec
    FreshnessStoriesSpec.spec
    FreshnessMintVectorsSpec.spec
    FreshnessReplySpec.spec
    ConsumerClausesSpec.spec
    ReleaseSpec.spec
    RequestShapeSpec.spec
    ReaderStatusSpec.spec
    ReleaseIdentitySpec.spec
    MigrationTypesSpec.spec
    IndexedSignaturesSpec.spec
