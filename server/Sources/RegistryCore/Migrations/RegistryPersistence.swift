import FluentKit

/// Phase 1 영속 계층의 마이그레이션 레지스트리.
public enum RegistryPersistence {
    /// 도메인 스키마 마이그레이션을 **의존(FK) 순서**대로 반환한다.
    /// Fluent는 등록 순서대로 적용하고 역순으로 revert하므로, 부모 테이블이 먼저 온다.
    public static func migrations(existingPasskeyRPID: String? = nil) -> [any AsyncMigration] {
        [
            CreateOrganization(),
            CreateUser(),
            CreateMembership(),
            CreatePackageScope(),
            CreatePackage(),
            CreateRelease(),
            CreateManifestDocument(),
            CreateArtifact(),
            CreateRepositoryMapping(),
            CreateMirrorProfile(),
            CreateToken(),
            CreateAuditEvent(),
            // Phase 4 인증 계층용 추가 컬럼(기존 테이블 생성 후 적용 — 컬럼 추가만이라 FK 순서 무관).
            AddPasswordHashToUser(),
            AddTokenUsageColumns(),
            AddAuditEventIP(),
            // #50: packages.visibility 컬럼(기존 행 public 백필 → 신규 private 기본; 컬럼 추가만이라 FK 순서 무관).
            AddPackageVisibility(),
            // tokens.scopes CHECK를 Phase 4 세분 스코프(package:*/org:*)까지 허용하도록 확장(CreateToken 뒤).
            WidenTokenScopeCheck(),
            // 대시보드 로그인 세션(users를 FK 참조하므로 CreateUser 뒤).
            CreateSession(),
            // #183: org 감사 조회 인덱스(audit_events 존재 후 — 인덱스 추가만이라 순서 무관, 끝에 append).
            AddAuditEventOrgCreatedIndex(),
            // Phase 8 #79: JFrog 연동(organization FK만 있는 독립 테이블 — 순서 무관, 끝에 append).
            CreateJFrogIntegration(),
            CreateSigningCertificate(),
            CreateSigningTrustRoot(),
            CreateReleaseSignature(),
            CreatePackageSigningPolicy(),
            EnforceAuditEventImmutability(),
            AddAuditEventOutcome(),
            CreateSigningCertificateRequest(),
            CreateArtifactStorageClaims(),
            CreateAccountActionToken(),
            CreateAccountEmailVerification(),
            CreateOrganizationSubscription(),
            CreateTransferRecord(),
            CreateJobRun(),
            CreateUsageRollup(),
            CreateBillingWebhookEvent(),
            CreateAccountTeamSecurity(),
            AddTOTPLockout(),
            CreateSigningCertificateRevocation(),
            CreateObservation(),
            AddMirrorAdminScope(),
            CreateOrganizationSSO(),
            CreateSSOIdentity(),
            AddBillingState(),
            EncryptBillingKeys(),
            AddReleaseMetadata(),
            AddPackageSearch(),
            CreatePublishJob(),
            AddPasskeyRelyingParty(originalRPID: existingPasskeyRPID),
            CreateTeams(),
            CreatePackageAccess(),
            CreateBillingConfirmation(),
            AddBillingRequestIdentity(),
            CreateBillingUsageInvoices(),
            CreateSocialLogin(),
            AddAuthenticationChallengeContext(),
            CreateOperatorAccounts(),
            CreateOperatorBootstrap(),
            AddOperatorAuditReason(),
            CreateReleaseQuarantine(),
            CreateOperatorPaymentCancellation(),
            AddScheduledJobLease(),
            CreateDownloadTransferReferences(),
            CreateDownloadDeliveryEvents(),
            CreateDownloadTransferBillingCutover(),
            CreateDownloadDeliverySpoolCheckpoint(),
            AddDownloadDeliverySpoolReadiness(),
            AddDownloadDeliveryUsageIndexes(),
            ProtectBillingOrderOrganization(),
            CreateTrustedPublishingTokenUses(),
            CreateTrustedPublishCredentials(),
            CreateReleaseProvenance(),
            CreateReleaseSBOM(),
        ]
    }
}
