// Synthetic SSR responses for the signed and unsigned detail screens.
export const signature = {
      publisherSignature: { present: true, format: "cms-1.0.0", signerSubject: "Acme iOS signing fixture", signerFingerprint: "b".repeat(64), signerPublicKeyFingerprint: "c".repeat(64) },
      registryAttestation: { present: false, format: null },
    };
export const inventory = {
      publishAuthorization: "trustedPublisher",
      policyEvaluation: { decision: "warn", evaluatedAt: "2026-11-01T09:30:00Z", osvCoverage: "complete" },
      entries: [{
        provenance: { documentSHA256: "d".repeat(64), archiveSHA256: "e".repeat(64), builderID: "https://github.com/actions/runner/github-hosted", verifiedAt: "2026-11-01T09:31:00Z" },
        sbom: { documentSHA256: "f".repeat(64), provenanceSHA256: "d".repeat(64), archiveSHA256: "e".repeat(64), linkedAt: "2026-11-01T09:32:00Z" },
      }],
    };
