import { act, cleanup, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import type { CertificateDetail as Detail } from "@/lib/api/dashboard-signing";
import { CertificateDetail } from "./CertificateDetail";

const { request } = vi.hoisted(() => ({ request: vi.fn() }));
vi.mock("@/lib/api/dashboard-signing", () => ({ dashboardRequest: request }));
afterEach(() => { cleanup(); request.mockReset(); });

const orgs = [{ id: "org1", name: "Acme", slug: "acme", role: "owner" as const }];
const certificate: Detail = {
  id: "cert1", subject: "CN=Fixture package signing", issuer: "Registry CA",
  fingerprint: "ab".repeat(32), serial: "01020304",
  notBefore: "2026-01-01T00:00:00Z", notAfter: "2027-01-01T00:00:00Z",
  eku: ["codeSigning"], chain: ["Registry CA"], status: "active",
  approvalStatus: "active", signedReleases: [],
};

for (const [locale, title] of [["ko", "인증서 상세"], ["en", "Certificate details"], ["ja", "証明書の詳細"]] as const) {
  it(`${locale}: keeps one meaningful page heading while loading and displays the provided subject`, async () => {
    let resolve!: (value: Detail) => void;
    request.mockReturnValueOnce(new Promise<Detail>(done => { resolve = done; }));
    render(<CertificateDetail id="cert1" orgs={orgs} locale={locale} t={getDictionary(locale).signingUI} />);
    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(title);
    await act(async () => { resolve(certificate); });
    expect(screen.getAllByRole("heading", { level: 1 })).toHaveLength(1);
    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(certificate.subject);
  });
}

it("keeps the detail heading on a failed read without fabricating a certificate subject", async () => {
  request.mockRejectedValueOnce(new Error("fixture unavailable"));
  const t = getDictionary("en").signingUI;
  render(<CertificateDetail id="cert1" orgs={orgs} locale="en" t={t} />);
  expect(await screen.findByRole("alert")).toHaveTextContent(t.errors.server);
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("Certificate details");
  expect(screen.queryByText(certificate.subject)).not.toBeInTheDocument();
});
