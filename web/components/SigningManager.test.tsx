import { selectOption } from "../test/select-option";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { SigningManager } from "./SigningManager";
import { ReleaseSignature } from "./ReleaseSignature";
import type { components } from "@/lib/api/management";
const { get, post, patch, put, remove } = vi.hoisted(() => ({
  get: vi.fn(),
  post: vi.fn(),
  patch: vi.fn(),
  put: vi.fn(),
  remove: vi.fn(),
}));
vi.mock("@/lib/api/client", () => ({
  createManagementClient: () => ({ GET: get, POST: post, PATCH: patch, PUT: put, DELETE: remove }),
}));
const assign = vi.fn();
Object.defineProperty(window, "location", { value: { assign }, writable: true });
const org = { id: "org1", slug: "acme", name: "Acme", role: "owner" as const };
const cert: components["schemas"]["SigningCertificate"] = {
  id: "c1",
  organizationID: org.id,
  subject: "Acme signing",
  issuer: "Acme CA",
  fingerprint: "cert-sha256",
  publicKeyFingerprint: "key-sha256",
  notBefore: "2026-01-01",
  notAfter: "2027-01-01",
  status: "active",
  kind: "publisherSignature",
  pem: "not rendered",
  decision: "expiringSoon",
  diagnostic: { severity: "경고", title: "Expires soon" },
};
const root = {
  id: "r1",
  organizationID: org.id,
  name: "Acme root",
  fingerprint: "root-sha256",
  der: "not rendered",
  subject: "Root CA",
  notBefore: "2026-01-01",
  notAfter: "2027-01-01",
};
const result = (data: unknown, status = 200) => ({
  data: status < 400 ? data : undefined,
  response: { ok: status < 400, status },
});
const t = getDictionary("ko").signingUI;
beforeEach(() => {
  vi.clearAllMocks();
  get.mockImplementation((path: string) =>
    Promise.resolve(
      result(path.endsWith("/certificate-requests") ? [] : path.endsWith("/certificates") ? [cert] : path.endsWith("/trust-roots") ? [root] : { policy: null }),
    ),
  );
  post.mockResolvedValue(result(cert, 201));
  patch.mockResolvedValue(result(cert));
  remove.mockResolvedValue(result({ policy: null }));
  put.mockImplementation((_path, opts) => Promise.resolve(result({ policy: opts.body })));
});
async function mount(
  view: "overview" | "certificates" | "trustRoots" = "certificates",
  role: "owner" | "member" = "owner",
  locale = "ko",
) {
  render(
    <SigningManager locale={locale} labels={getDictionary(locale).signingUI} orgs={[{ ...org, role }]} view={view} />,
  );
  await waitFor(() => expect(screen.queryByRole("status")).not.toBeInTheDocument());
}
function lookup() {
  fireEvent.change(screen.getByLabelText(t.scope), { target: { value: "acme" } });
  fireEvent.change(screen.getByLabelText(t.package), { target: { value: "kit" } });
  fireEvent.click(screen.getByRole("button", { name: t.load }));
}
describe("signing UI", () => {
  it.each(locales)("%s certificate metadata and server decision", async (locale) => {
    await mount("certificates", "owner", locale);
    const l = getDictionary(locale).signingUI;
    expect(screen.getByText(cert.subject)).toBeInTheDocument();
    expect(screen.getByText(l.decisions.expiringSoon)).toHaveClass("text-warning");
    expect(screen.getByText(`${l.fingerprint}: ${cert.fingerprint}`)).toBeInTheDocument();
    expect(document.body.innerHTML).not.toContain(cert.pem);
  });
  it("summarizes API decisions without computing dates", async () => {
    await mount("overview");
    expect(screen.getByText(`${t.expiringSoon}: 1`)).toBeInTheDocument();
    expect(screen.getByText(`${t.expired}: 0`)).toBeInTheDocument();
    expect(screen.getByText(`${t.trustRoots}: 1`)).toBeInTheDocument();
  });
  it("registers PEM, clears input and preserves server kind", async () => {
    await mount();
    fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "public PEM" } });
    selectOption(screen.getByLabelText(t.kind), t.registryAttestation);
    fireEvent.click(screen.getByRole("button", { name: t.create }));
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith("/api/orgs/{id}/signing/certificates", {
        params: { path: { id: org.id } },
        body: { pem: "public PEM", kind: "registryAttestation" },
      }),
    );
    expect(screen.getByLabelText(t.pem)).toHaveValue("");
  });
  it.each([404, 409, 422, 413, 500])("%i upload failure never echoes private key and allows retry", async (status) => {
    await mount();
    post.mockResolvedValue(result({ detail: "PRIVATE KEY secret" }, status));
    fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "PRIVATE KEY secret" } });
    fireEvent.click(screen.getByRole("button", { name: t.create }));
    await screen.findByRole("alert");
    expect(screen.getByLabelText(t.pem)).toHaveValue("");
    expect(document.body.innerHTML).not.toContain("PRIVATE KEY secret");
    expect(screen.getByRole("button", { name: t.create })).toBeEnabled();
  });
  it("network exception is not reflected", async () => {
    await mount();
    post.mockRejectedValue(new Error("PRIVATE KEY secret"));
    fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "PRIVATE KEY secret" } });
    fireEvent.click(screen.getByRole("button", { name: t.create }));
    expect(await screen.findByRole("alert")).toHaveTextContent(t.errors.server);
    expect(document.body.innerHTML).not.toContain("PRIVATE KEY secret");
  });
  it("patches status and reloads all certificates", async () => {
    await mount();
    fireEvent.click(screen.getByRole("button", { name: new RegExp(`^${t.statuses.blocked}: `) }));
    await waitFor(() =>
      expect(patch).toHaveBeenCalledWith("/api/orgs/{id}/signing/certificates/{certificateId}", {
        params: { path: { id: org.id, certificateId: cert.id } },
        body: { status: "blocked" },
      }),
    );
    await waitFor(() => expect(get.mock.calls.filter((c) => c[0].endsWith("/certificates"))).toHaveLength(2));
    // 인증서 화면은 신뢰 루트를 읽지 않는다 — 무관한 조회의 실패가 이 화면을 가리지 않는다.
    expect(get.mock.calls.filter((c) => c[0].endsWith("/trust-roots"))).toHaveLength(0);
  });
  it("members cannot upload or change status", async () => {
    await mount("certificates", "member");
    expect(screen.getByRole("button", { name: t.create }).closest("fieldset")).toBeDisabled();
    expect(screen.getByRole("button", { name: new RegExp(`^${t.statuses.blocked}: `) })).toBeDisabled();
    expect(screen.getByText(t.ownerOnly)).toBeInTheDocument();
  });
  it("trust root register and delete", async () => {
    await mount("trustRoots");
    fireEvent.change(screen.getByLabelText(t.name), { target: { value: "New root" } });
    fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "ROOT PEM" } });
    fireEvent.click(screen.getByRole("button", { name: t.create }));
    await waitFor(() =>
      expect(post).toHaveBeenCalledWith("/api/orgs/{id}/signing/trust-roots", {
        params: { path: { id: org.id } },
        body: { name: "New root", pem: "ROOT PEM" },
      }),
    );
    await waitFor(() => expect(screen.getByRole("button", { name: `${t.remove}: ${root.name}` })).toBeEnabled());
    fireEvent.click(screen.getByRole("button", { name: `${t.remove}: ${root.name}` }));
    await waitFor(() =>
      expect(remove).toHaveBeenCalledWith("/api/orgs/{id}/signing/trust-roots/{trustRootId}", {
        params: { path: { id: org.id, trustRootId: root.id } },
      }),
    );
  });
  it("policy selects publicKeyFingerprint, saves and deletes", async () => {
    await mount("overview");
    lookup();
    await screen.findByText(t.noPolicy);
    fireEvent.click(screen.getByLabelText(`${cert.subject} · ${cert.publicKeyFingerprint}`));
    fireEvent.click(screen.getByLabelText(t.requireSignature));
    selectOption(screen.getByLabelText(t.enforcement), t.reject);
    fireEvent.click(screen.getByRole("button", { name: t.save }));
    await waitFor(() =>
      expect(put).toHaveBeenCalledWith("/api/orgs/{id}/packages/{scope}/{name}/signing-policy", {
        params: { path: { id: org.id, scope: "acme", name: "kit" } },
        body: { requireSignature: true, enforcement: "reject", allowedSigners: [cert.publicKeyFingerprint] },
      }),
    );
    await screen.findByText(t.saved);
    // 저장 뒤에 값을 고치면 «저장됨» 표시는 사라진다.
    selectOption(screen.getByLabelText(t.enforcement), t.warn);
    expect(screen.queryByText(t.saved)).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: t.remove }));
    await screen.findByText(t.noPolicy);
  });
  it("404 is inaccessible, not an empty policy", async () => {
    await mount("overview");
    get.mockResolvedValue(result({}, 404));
    lookup();
    expect(await screen.findByRole("alert")).toHaveTextContent(t.errors.notFound);
    expect(screen.queryByText(t.noPolicy)).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: t.save })).not.toBeInTheDocument();
  });
  it("release distinguishes publisher signature from unavailable attestation", async () => {
    get.mockResolvedValue(
      result({
        publisherSignature: { present: true, signerSubject: cert.subject, signerFingerprint: cert.fingerprint },
        registryAttestation: { present: false },
      }),
    );
    render(<ReleaseSignature locale="ko" org={org.id} scope="acme" name="kit" version="1.0.0" labels={t} />);
    expect(await screen.findByText(t.present)).toBeInTheDocument();
    expect(screen.getByText(t.unavailable)).toBeInTheDocument();
    expect(screen.getByText(cert.subject)).toBeInTheDocument();
  });
  it("links verified provenance and linked SBOM without marking an unlinked SBOM available", async () => {
    const digest = "a".repeat(64);
    const unlinkedDigest = "b".repeat(64);
    const provenance = {
      documentSHA256: digest, archiveSHA256: "c".repeat(64), builderID: "builder",
      verifiedAt: "2026-12-07T01:00:00Z",
    };
    get.mockResolvedValueOnce(result({ publisherSignature: { present: false }, registryAttestation: { present: false } }));
    get.mockResolvedValueOnce(result({ entries: [
      { provenance, sbom: { documentSHA256: "d".repeat(64), provenanceSHA256: digest, archiveSHA256: provenance.archiveSHA256, linkedAt: provenance.verifiedAt } },
      { provenance: { ...provenance, documentSHA256: unlinkedDigest } },
    ] }));
    render(<ReleaseSignature locale="ko" org={org.id} scope="acme" name="kit" version="1.0.0" labels={t} />);

    const path = `/api/orgs/${org.id}/packages/acme/kit/releases/1.0.0/provenance`;
    expect(await screen.findByRole("link", { name: t.downloadSBOM })).toHaveAttribute("href", `${path}/${digest}/sbom`);
    const links = screen.getAllByRole("link", { name: t.downloadProvenance });
    expect(links.map(link => link.getAttribute("href"))).toEqual([`${path}/${digest}`, `${path}/${unlinkedDigest}`]);
    expect(screen.getByText(t.sbomNotLinked)).toBeInTheDocument();
  });
  it("shows the stored policy warning even without provenance", async () => {
    get.mockResolvedValueOnce(result({ publisherSignature: { present: false }, registryAttestation: { present: false } }));
    get.mockResolvedValueOnce(result({ entries: [], publishAuthorization: "trustedPublisher", policyEvaluation: { decision: "warn", evaluatedAt: "2026-12-07T01:00:00Z", osvCoverage: "stale" } }));
    render(<ReleaseSignature locale="ko" org={org.id} scope="acme" name="kit" version="1.0.0" labels={t} />);

    expect(await screen.findByText(t.releasePolicyDecision.warn)).toBeInTheDocument();
    expect(screen.getByText(t.releasePublishCredential.trustedPublisher)).toBeInTheDocument();
    expect(screen.getByRole("heading", { name: t.releaseOSVCoverage })).toBeInTheDocument();
    expect(screen.getByText(t.releaseOSVCoverageStatus.stale)).toBeInTheDocument();
    expect(screen.getByText(t.releaseEvidenceEmpty)).toBeInTheDocument();
    expect(screen.queryByText(t.releasePolicyDecision.allow)).not.toBeInTheDocument();
  });
  it("release 404 does not claim unsigned", async () => {
    get.mockResolvedValue(result({}, 404));
    render(<ReleaseSignature locale="ko" org={org.id} scope="acme" name="kit" version="1.0.0" labels={t} />);
    await screen.findByRole("alert");
    expect(screen.queryByText(t.absent)).not.toBeInTheDocument();
  });
});

it("a new page organization context discards stale response and PEM", async () => {
  let finish: (value: unknown) => void = () => {};
  get.mockImplementation((path: string, opts) =>
    opts.params.path.id === org.id
      ? new Promise((resolve) => {
          if (path.endsWith("/certificates")) finish = resolve;
          else resolve(result([]));
        })
      : Promise.resolve(result([])),
  );
  const orgs = [org, { ...org, id: "org2", name: "Other" }];
  const { rerender } = render(
    <SigningManager locale="ko" labels={t} orgs={orgs} initialOrg="org1" view="certificates" />,
  );
  rerender(<SigningManager locale="ko" labels={t} orgs={orgs} initialOrg="org2" view="certificates" />);
  await screen.findByRole("region", { name: t.certificates });
  expect(screen.getByRole("region", { name: t.certificates })).toHaveTextContent(t.empty);
  finish(result([cert]));
  await waitFor(() => expect(screen.queryByText(cert.subject)).not.toBeInTheDocument());
});
it("empty and no-organization states", async () => {
  render(<SigningManager locale="ko" labels={t} orgs={[]} view="overview" />);
  expect(screen.getByText(t.noOrg)).toBeInTheDocument();
  expect(get).not.toHaveBeenCalled();
});
it("member can read policy but cannot modify it", async () => {
  await mount("overview", "member");
  lookup();
  await screen.findByText(t.noPolicy);
  expect(screen.getByRole("button", { name: t.save }).closest("fieldset")).toBeDisabled();
});
it("unsigned release is distinct from unavailable attestation", async () => {
  get.mockResolvedValue(result({ publisherSignature: { present: false }, registryAttestation: { present: false } }));
  render(
    <ReleaseSignature
      locale="ja"
      org={org.id}
      scope="acme"
      name="kit"
      version="1.0.0"
      labels={getDictionary("ja").signingUI}
    />,
  );
  expect(await screen.findByText(getDictionary("ja").signingUI.absent)).toBeInTheDocument();
  expect(screen.getByText(getDictionary("ja").signingUI.unavailable)).toBeInTheDocument();
});
it("requires page selection rather than restoring tab storage", async () => {
  sessionStorage.setItem("signing.org", "org2");
  get.mockImplementation(() => Promise.resolve(result([])));
  const orgs = [org, { ...org, id: "org2", name: "Other" }];
  render(<SigningManager locale="ko" labels={getDictionary("ko").signingUI} orgs={orgs} view="certificates" />);
  expect(screen.getByText(t.noOrg)).toBeInTheDocument();
  expect(get).not.toHaveBeenCalled();
  cleanup();
  render(
    <SigningManager
      locale="ko"
      labels={getDictionary("ko").signingUI}
      orgs={orgs}
      view="certificates"
      initialOrg="org1"
    />,
  );
  await screen.findByRole("region", { name: t.certificates });
  expect(get.mock.calls.every(([, options]) => options.params.path.id === "org1")).toBe(true);
  expect(sessionStorage.getItem("signing.org")).toBe("org2");
  sessionStorage.clear();
});

const approval = { id: "request1", certificateID: cert.id, fingerprint: cert.fingerprint,
  publicKeyFingerprint: cert.publicKeyFingerprint, status: "pending", certificateStatus: "blocked",
  createdAt: "2026-10-27T00:00:00Z", decidedAt: null };
it.each(["approve", "reject"])("submits %s for an owner request and refreshes", async (decision) => {
  get.mockImplementation((path: string) => Promise.resolve(result(path.endsWith("/certificate-requests") ? [approval] : [cert])));
  await mount();
  fireEvent.click(screen.getByRole("button", { name: `${decision === "approve" ? "승인" : "반려"}: ${cert.fingerprint}` }));
  await waitFor(() => expect(post).toHaveBeenCalledWith("/api/orgs/{id}/signing/certificate-requests/{requestId}/decision", {
    params: { path: { id: org.id, requestId: approval.id } }, body: { decision },
  }));
  await waitFor(() => expect(get.mock.calls.filter(c => c[0].endsWith("/certificate-requests"))).toHaveLength(2));
});
it("keeps owner approval records inaccessible in the member UI", async () => {
  await mount("certificates", "member");
  expect(get.mock.calls.some(c => c[0].endsWith("/certificate-requests"))).toBe(false);
  expect(screen.queryByRole("button", { name: /^승인:/ })).not.toBeInTheDocument();
});
it("registers a pending signer without changing the direct registration default", async () => {
  await mount();
  fireEvent.click(screen.getByRole("checkbox", { name: /승인 요청으로 등록/ }));
  fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "public PEM" } });
  fireEvent.click(screen.getByRole("button", { name: t.create }));
  await waitFor(() => expect(post).toHaveBeenCalledWith("/api/orgs/{id}/signing/certificate-requests", {
    params: { path: { id: org.id } }, body: { pem: "public PEM", kind: "publisherSignature" },
  }));
  expect(screen.getByLabelText(t.pem)).toHaveValue("");
});
it("does not reactivate an already decided request", async () => {
  get.mockImplementation((path: string) => Promise.resolve(result(path.endsWith("/certificate-requests") ? [{ ...approval, status: "approved", certificateStatus: "revoked" }] : [cert])));
  await mount();
  expect(screen.getByRole("button", { name: `승인: ${cert.fingerprint}` })).toBeDisabled();
  expect(screen.getByRole("button", { name: `반려: ${cert.fingerprint}` })).toBeDisabled();
  expect(post).not.toHaveBeenCalled();
});
it("shows a generic conflict without displaying the failed decision response", async () => {
  get.mockImplementation((path: string) => Promise.resolve(result(path.endsWith("/certificate-requests") ? [approval] : [cert])));
  post.mockResolvedValue(result({ detail: "PRIVATE KEY secret" }, 409));
  await mount();
  fireEvent.click(screen.getByRole("button", { name: `승인: ${cert.fingerprint}` }));
  expect(await screen.findByRole("alert")).toHaveTextContent(t.errors.conflict);
  expect(document.body.innerHTML).not.toContain("PRIVATE KEY secret");
});
