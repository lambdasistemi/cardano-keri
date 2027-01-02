module Main (main) where

import Cardano.KERI.Deployment.AdvanceAttestationBoundarySpec qualified as AdvanceAttestationBoundarySpec
import Cardano.KERI.Deployment.AttestationBoundarySpec qualified as AttestationBoundarySpec
import Cardano.KERI.Deployment.BountyEntitlementSpec qualified as BountyEntitlementSpec
import Cardano.KERI.Deployment.ChunkCertificateDeploymentSpec qualified as ChunkCertificateDeploymentSpec
import Cardano.KERI.Deployment.GleifRootSpec qualified as GleifRootSpec
import Cardano.KERI.Deployment.KELSpec qualified as KELSpec
import Cardano.KERI.Deployment.ReadSettingsBuiltSpec qualified as ReadSettingsBuiltSpec
import Cardano.KERI.Deployment.RefutationRuleSpec qualified as RefutationRuleSpec
import Cardano.KERI.Deployment.RegistrationEvidenceSpec qualified as RegistrationEvidenceSpec
import Cardano.KERI.Deployment.RegistrationTraitsSpec qualified as RegistrationTraitsSpec
import Cardano.KERI.Deployment.RegistryAdvanceClaimSpec qualified as RegistryAdvanceClaimSpec
import Cardano.KERI.Deployment.RegistryAdvanceEnoughSpec qualified as RegistryAdvanceEnoughSpec
import Cardano.KERI.Deployment.RegistryAdvanceEvaluationSpec qualified as RegistryAdvanceEvaluationSpec
import Cardano.KERI.Deployment.RegistryAdvanceNoticeSpec qualified as RegistryAdvanceNoticeSpec
import Cardano.KERI.Deployment.RegistryAdvanceSelectionSpec qualified as RegistryAdvanceSelectionSpec
import Cardano.KERI.Deployment.RegistryAdvanceSpec qualified as RegistryAdvanceSpec
import Cardano.KERI.Deployment.RegistryApplicationSpec qualified as RegistryApplicationSpec
import Cardano.KERI.Deployment.RegistryAttemptSpec qualified as RegistryAttemptSpec
import Cardano.KERI.Deployment.RegistryAttestationCommandSpec qualified as RegistryAttestationCommandSpec
import Cardano.KERI.Deployment.RegistryAttestationCommandsSpec qualified as RegistryAttestationCommandsSpec
import Cardano.KERI.Deployment.RegistryAttestationPublishSpec qualified as RegistryAttestationPublishSpec
import Cardano.KERI.Deployment.RegistryAttestationSpec qualified as RegistryAttestationSpec
import Cardano.KERI.Deployment.RegistryBookingCommandSpec qualified as RegistryBookingCommandSpec
import Cardano.KERI.Deployment.RegistryBookingEvaluationSpec qualified as RegistryBookingEvaluationSpec
import Cardano.KERI.Deployment.RegistryBookingShapeSpec qualified as RegistryBookingShapeSpec
import Cardano.KERI.Deployment.RegistryBudgetSpec qualified as RegistryBudgetSpec
import Cardano.KERI.Deployment.RegistryChunkCertificateSpec qualified as RegistryChunkCertificateSpec
import Cardano.KERI.Deployment.RegistryClaimCommandSpec qualified as RegistryClaimCommandSpec
import Cardano.KERI.Deployment.RegistryClaimRuleSpec qualified as RegistryClaimRuleSpec
import Cardano.KERI.Deployment.RegistryClaimSpec qualified as RegistryClaimSpec
import Cardano.KERI.Deployment.RegistryClaimValueTraceSpec qualified as RegistryClaimValueTraceSpec
import Cardano.KERI.Deployment.RegistryCollateralSpec qualified as RegistryCollateralSpec
import Cardano.KERI.Deployment.RegistryCommandDumpSpec qualified as RegistryCommandDumpSpec
import Cardano.KERI.Deployment.RegistryCommandLineBuiltSpec qualified as RegistryCommandLineBuiltSpec
import Cardano.KERI.Deployment.RegistryCommandSpec qualified as RegistryCommandSpec
import Cardano.KERI.Deployment.RegistryDeployEvaluationSpec qualified as RegistryDeployEvaluationSpec
import Cardano.KERI.Deployment.RegistryDeploySpec qualified as RegistryDeploySpec
import Cardano.KERI.Deployment.RegistryDerivationSpec qualified as RegistryDerivationSpec
import Cardano.KERI.Deployment.RegistryEncodersSpec qualified as RegistryEncodersSpec
import Cardano.KERI.Deployment.RegistryFilesSpec qualified as RegistryFilesSpec
import Cardano.KERI.Deployment.RegistryFoldDiscoverySpec qualified as RegistryFoldDiscoverySpec
import Cardano.KERI.Deployment.RegistryFoldSpec qualified as RegistryFoldSpec
import Cardano.KERI.Deployment.RegistryFoldV3Spec qualified as RegistryFoldV3Spec
import Cardano.KERI.Deployment.RegistryFutureDatumSpec qualified as RegistryFutureDatumSpec
import Cardano.KERI.Deployment.RegistryGoldenReceiptSpec qualified as RegistryGoldenReceiptSpec
import Cardano.KERI.Deployment.RegistryLedgerCommandSpec qualified as RegistryLedgerCommandSpec
import Cardano.KERI.Deployment.RegistryLedgerRefusalSpec qualified as RegistryLedgerRefusalSpec
import Cardano.KERI.Deployment.RegistryLegacyRecordCommandSpec qualified as RegistryLegacyRecordCommandSpec
import Cardano.KERI.Deployment.RegistryLiftCommandSpec qualified as RegistryLiftCommandSpec
import Cardano.KERI.Deployment.RegistryLiftSpec qualified as RegistryLiftSpec
import Cardano.KERI.Deployment.RegistryOneOutputSpec qualified as RegistryOneOutputSpec
import Cardano.KERI.Deployment.RegistryOverlayCommandSpec qualified as RegistryOverlayCommandSpec
import Cardano.KERI.Deployment.RegistryProtectedRefutationSpec qualified as RegistryProtectedRefutationSpec
import Cardano.KERI.Deployment.RegistryProviderOpenerSpec qualified as RegistryProviderOpenerSpec
import Cardano.KERI.Deployment.RegistryProviderRefusalSpec qualified as RegistryProviderRefusalSpec
import Cardano.KERI.Deployment.RegistryProviderSpec qualified as RegistryProviderSpec
import Cardano.KERI.Deployment.RegistryProviderTraceSpec qualified as RegistryProviderTraceSpec
import Cardano.KERI.Deployment.RegistryReadbackCommandSpec qualified as RegistryReadbackCommandSpec
import Cardano.KERI.Deployment.RegistryReadbackSpec qualified as RegistryReadbackSpec
import Cardano.KERI.Deployment.RegistryRebuildSpec qualified as RegistryRebuildSpec
import Cardano.KERI.Deployment.RegistryRecordedWalletSpec qualified as RegistryRecordedWalletSpec
import Cardano.KERI.Deployment.RegistryRegisterRehearsalSpec qualified as RegistryRegisterRehearsalSpec
import Cardano.KERI.Deployment.RegistryRegisterReuseSpec qualified as RegistryRegisterReuseSpec
import Cardano.KERI.Deployment.RegistryRegisterSpec qualified as RegistryRegisterSpec
import Cardano.KERI.Deployment.RegistryRegisterStagesSpec qualified as RegistryRegisterStagesSpec
import Cardano.KERI.Deployment.RegistryRepaymentFundingSpec qualified as RegistryRepaymentFundingSpec
import Cardano.KERI.Deployment.RegistryReplaySpec qualified as RegistryReplaySpec
import Cardano.KERI.Deployment.RegistryRequestSpec qualified as RegistryRequestSpec
import Cardano.KERI.Deployment.RegistryReturnCommandSpec qualified as RegistryReturnCommandSpec
import Cardano.KERI.Deployment.RegistryReturnSpec qualified as RegistryReturnSpec
import Cardano.KERI.Deployment.RegistryScriptsSpec qualified as RegistryScriptsSpec
import Cardano.KERI.Deployment.RegistrySessionReadsSpec qualified as RegistrySessionReadsSpec
import Cardano.KERI.Deployment.RegistrySettleCommandSpec qualified as RegistrySettleCommandSpec
import Cardano.KERI.Deployment.RegistrySettleSpec qualified as RegistrySettleSpec
import Cardano.KERI.Deployment.RegistryShortDepositSpec qualified as RegistryShortDepositSpec
import Cardano.KERI.Deployment.RegistryShownAddressSpec qualified as RegistryShownAddressSpec
import Cardano.KERI.Deployment.RegistrySingularSignerSpec qualified as RegistrySingularSignerSpec
import Cardano.KERI.Deployment.RegistryStatusSpec qualified as RegistryStatusSpec
import Cardano.KERI.Deployment.RegistrySuspensionEvaluationSpec qualified as RegistrySuspensionEvaluationSpec
import Cardano.KERI.Deployment.RegistryTransactionDumpSpec qualified as RegistryTransactionDumpSpec
import Cardano.KERI.Deployment.RegistryTransactionsSpec qualified as RegistryTransactionsSpec
import Cardano.KERI.Deployment.RegistryUnreadSpec qualified as RegistryUnreadSpec
import Cardano.KERI.Deployment.RegistryValidityEndSpec qualified as RegistryValidityEndSpec
import Cardano.KERI.Deployment.RegistryVaultDeployExpirySpec qualified as RegistryVaultDeployExpirySpec
import Cardano.KERI.Deployment.RegistryVaultRecoverySpec qualified as RegistryVaultRecoverySpec
import Cardano.KERI.Deployment.RegistryVaultSpec qualified as RegistryVaultSpec
import Cardano.KERI.Deployment.RegistryWalletBundleSpec qualified as RegistryWalletBundleSpec
import Cardano.KERI.Deployment.RegistryWalletSendSpec qualified as RegistryWalletSendSpec
import Cardano.KERI.Deployment.RegistryWriterEvidenceSpec qualified as RegistryWriterEvidenceSpec
import Cardano.KERI.Deployment.ReleaseTermsSpec qualified as ReleaseTermsSpec
import Cardano.KERI.Deployment.RulesPackageSpec qualified as RulesPackageSpec
import Cardano.KERI.Deployment.ScriptAritySpec qualified as ScriptAritySpec
import Cardano.KERI.Deployment.SignerFixtureBodiesSpec qualified as SignerFixtureBodiesSpec
import Cardano.KERI.Deployment.SpellingExportSpec qualified as SpellingExportSpec
import Cardano.KERI.Deployment.TransactionRuntimeSpec qualified as TransactionRuntimeSpec
import Cardano.KERI.Deployment.WalletHoldingSpec qualified as WalletHoldingSpec
import Test.Hspec (hspec)

-- | The deployment suite. The source census and the register identity emission are the executable of "Cardano.KERI.Deployment.ScriptCensus".
main :: IO ()
main = suite

suite :: IO ()
suite = hspec $ do
    SpellingExportSpec.spec
    RegistryBudgetSpec.spec
    KELSpec.spec
    RefutationRuleSpec.spec
    RegistrationEvidenceSpec.spec
    RegistrationTraitsSpec.spec
    RegistryReadbackSpec.spec
    RegistryReadbackCommandSpec.spec
    RegistryUnreadSpec.spec
    RegistryShownAddressSpec.spec
    RegistryFutureDatumSpec.spec
    BountyEntitlementSpec.spec
    RegistryScriptsSpec.spec
    AttestationBoundarySpec.spec
    AdvanceAttestationBoundarySpec.spec
    RegistryAdvanceEvaluationSpec.spec
    RegistrySuspensionEvaluationSpec.spec
    RegistryAdvanceClaimSpec.spec
    RegistryAdvanceNoticeSpec.spec
    RegistryAdvanceSelectionSpec.spec
    RegistryFoldDiscoverySpec.spec
    RegistryAdvanceEnoughSpec.spec
    RegistryClaimRuleSpec.spec
    RegistryClaimCommandSpec.spec
    RegistryLiftSpec.spec
    RegistryClaimSpec.spec
    RegistrySettleCommandSpec.spec
    RegistrySettleSpec.spec
    RegistryLiftCommandSpec.spec
    RegistryAdvanceSpec.spec
    RegistryAdvanceSpec.boundSpec
    GleifRootSpec.spec
    RegistryWriterEvidenceSpec.spec
    RegistryFilesSpec.spec
    RegistryProviderOpenerSpec.spec
    RegistryProviderTraceSpec.spec
    RegistryProviderRefusalSpec.spec
    RegistryProviderSpec.spec
    RegistryLedgerCommandSpec.spec
    RegistryRecordedWalletSpec.spec
    RegistrySessionReadsSpec.spec
    RegistryValidityEndSpec.spec
    RegistryValidityEndSpec.readsSpec
    RegistryVaultDeployExpirySpec.spec
    RegistryVaultRecoverySpec.spec
    RegistryLedgerRefusalSpec.spec
    RegistryWalletSendSpec.spec
    RegistryWalletBundleSpec.spec
    RegistryDeploySpec.spec
    RegistryDeployEvaluationSpec.spec
    RegistryRequestSpec.spec
    RegistryReturnSpec.spec
    RegistryReturnCommandSpec.spec
    RegistryRepaymentFundingSpec.spec
    RegistryShortDepositSpec.spec
    RegistryShortDepositSpec.groupSpec
    RegistryChunkCertificateSpec.spec
    RegistryProtectedRefutationSpec.spec
    RegistryRegisterSpec.spec
    RegistryRegisterRehearsalSpec.spec
    RegistryRegisterReuseSpec.spec
    RegistryRegisterStagesSpec.spec
    RegistryRebuildSpec.spec
    WalletHoldingSpec.spec
    RegistryFoldSpec.spec
    RegistryReplaySpec.spec
    RegistryStatusSpec.spec
    RegistryApplicationSpec.spec
    RegistryAttestationCommandSpec.spec
    RegistryOverlayCommandSpec.spec
    RulesPackageSpec.spec
    SignerFixtureBodiesSpec.spec
    RegistryAttestationCommandsSpec.spec
    RegistryAttestationPublishSpec.spec
    RegistryAttestationSpec.spec
    RegistryOneOutputSpec.spec
    RegistryClaimValueTraceSpec.spec
    RegistryCollateralSpec.spec
    RegistryCommandDumpSpec.spec
    RegistryGoldenReceiptSpec.spec
    RegistryTransactionDumpSpec.spec
    RegistryFoldV3Spec.spec
    RegistryAttemptSpec.spec
    RegistryBookingCommandSpec.spec
    RegistryCommandSpec.spec
    RegistryTransactionsSpec.spec
    RegistryBookingShapeSpec.spec
    RegistryDerivationSpec.spec
    RegistryEncodersSpec.spec
    RegistryLegacyRecordCommandSpec.spec
    RegistryBookingEvaluationSpec.spec
    RegistrySingularSignerSpec.spec
    ReleaseTermsSpec.spec
    RegistryVaultSpec.spec
    RegistryVaultSpec.terminalSpec
    ReadSettingsBuiltSpec.spec
    RegistryCommandLineBuiltSpec.spec
    ScriptAritySpec.spec
    ChunkCertificateDeploymentSpec.spec
    TransactionRuntimeSpec.spec
