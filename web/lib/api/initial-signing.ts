import { redirect } from "next/navigation";
import { authenticatedGet } from "@/lib/auth/session";
import type { OrgMembership } from "./orgs";
import type { components } from "./management";
import type { CertificateDetail } from "./dashboard-signing";
import { safeSegment } from "./public-release";

type Schema = components["schemas"];
export type SigningView = "overview" | "certificates" | "trustRoots";
export type CertificateRow = Pick<Schema["SigningCertificate"],
  "id" | "fingerprint" | "publicKeyFingerprint" | "subject" | "issuer" | "notBefore" |
  "notAfter" | "status" | "kind" | "decision" | "diagnostic">;
export type RootRow = Pick<Schema["SigningTrustRoot"], "id" | "name" | "fingerprint" | "subject" | "notBefore" | "notAfter">;
export type SigningLists = {
  certificates: CertificateRow[];
  roots: RootRow[];
  requests: Schema["SigningCertificateRequest"][];
};
export type Initial<T> = { value: T } | { status: number };
export type ReleaseData = {
  signature: Schema["ReleaseSignature"];
  inventory: Schema["ReleaseProvenanceInventory"] | null;
};

// Call only after the route has resolved membership. Never forward an API
// response body verbatim to Flight. In particular exclude PEM, DER and secrets.
async function read<Body, T>(locale: string, org: OrgMembership, segments: string[],
  select: (body: Body) => T): Promise<Initial<T>> {
  if (![org.id, ...segments].every(safeSegment)) return { status: 404 };
  const url = "/api/orgs/" + [org.id, ...segments].map(encodeURIComponent).join("/");
  let response: Response | null;
  try { response = await authenticatedGet(url); }
  catch { return { status: 503 }; }
  if (!response || response.status === 401) redirect(`/${locale}/login`);
  if (response.status !== 200) return { status: response.status };
  try { return { value: select(await response.json() as Body) }; }
  catch { return { status: 503 }; }
}

export async function signingLists(locale: string, org: OrgMembership, view: SigningView): Promise<Initial<SigningLists>> {
  const [certificates, roots, requests] = await Promise.all([
    view === "trustRoots" ? null : read(locale, org, ["signing", "certificates"],
      (rows: Schema["SigningCertificate"][]) => rows.map(row => {
        if (row.organizationID !== org.id) throw Error("Certificate organization mismatch");
        const { id, fingerprint, publicKeyFingerprint, subject, issuer, notBefore, notAfter, status, kind, decision, diagnostic } = row;
        return { id, fingerprint, publicKeyFingerprint, subject, issuer, notBefore, notAfter, status, kind, decision,
          diagnostic: { severity: diagnostic.severity, title: diagnostic.title } };
      })),
    view === "certificates" ? null : read(locale, org, ["signing", "trust-roots"],
      (rows: Schema["SigningTrustRoot"][]) => rows.map(({ id, organizationID, name, fingerprint, subject, notBefore, notAfter }) => {
        if (organizationID !== org.id) throw Error("Trust root organization mismatch");
        return { id, name, fingerprint, subject, notBefore, notAfter };
      })),
    view !== "certificates" || org.role !== "owner" ? null : read(locale, org, ["signing", "certificate-requests"],
      (rows: Schema["SigningCertificateRequest"][]) => rows.map(({ id, certificateID, fingerprint, publicKeyFingerprint,
        status, certificateStatus, createdAt, decidedAt }) =>
        ({ id, certificateID, fingerprint, publicKeyFingerprint, status, certificateStatus, createdAt, decidedAt }))),
  ]);
  if (certificates && "status" in certificates) return certificates;
  if (roots && "status" in roots) return roots;
  if (requests && "status" in requests) return requests;
  return { value: { certificates: certificates?.value ?? [], roots: roots?.value ?? [], requests: requests?.value ?? [] } };
}

export function signingCertificate(locale: string, org: OrgMembership, id: string): Promise<Initial<CertificateDetail>> {
  return read(locale, org, ["signing", "certificates", id], (row: CertificateDetail & { organizationID: string }) => {
    if (row.organizationID !== org.id || row.id !== id) throw Error("Certificate identity mismatch");
    const { subject, issuer, fingerprint, serial, notBefore, notAfter, eku, chain, status, approvalStatus } = row;
    return { id, subject, issuer, fingerprint, serial, notBefore, notAfter, eku, chain, status, approvalStatus,
      signedReleases: row.signedReleases.map(({ scope, name, version }) => ({ scope, name, version })) };
  });
}

export async function releaseData(locale: string, org: OrgMembership, scope: string, name: string, version: string): Promise<Initial<ReleaseData>> {
  const path = ["packages", scope, name, "releases", version];
  const signature = await read(locale, org, [...path, "signature"], (row: Schema["ReleaseSignature"]) => ({
    publisherSignature: { present: row.publisherSignature.present, signerSubject: row.publisherSignature.signerSubject,
      signerFingerprint: row.publisherSignature.signerFingerprint },
    registryAttestation: { present: row.registryAttestation.present },
  }));
  if ("status" in signature) return signature;
  const inventory = await read(locale, org, [...path, "provenance"], (row: Schema["ReleaseProvenanceInventory"]) => ({
    publishAuthorization: row.publishAuthorization,
    policyEvaluation: row.policyEvaluation && { decision: row.policyEvaluation.decision,
      evaluatedAt: row.policyEvaluation.evaluatedAt, osvCoverage: row.policyEvaluation.osvCoverage },
    entries: row.entries.map(({ provenance: p, sbom: s }) => ({
      provenance: { documentSHA256: p.documentSHA256, archiveSHA256: p.archiveSHA256, builderID: p.builderID, verifiedAt: p.verifiedAt },
      sbom: s && { documentSHA256: s.documentSHA256, provenanceSHA256: s.provenanceSHA256, archiveSHA256: s.archiveSHA256, linkedAt: s.linkedAt },
    })),
  }));
  return { value: { signature: signature.value, inventory: "value" in inventory ? inventory.value : null } };
}
