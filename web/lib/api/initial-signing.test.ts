import { beforeEach, expect, it, vi } from "vitest";
import { authenticatedGet } from "@/lib/auth/session";
import { releaseData, signingCertificate, signingLists } from "./initial-signing";

vi.mock("@/lib/auth/session", () => ({ authenticatedGet: vi.fn() }));
vi.mock("next/navigation", () => ({ redirect: (url: string) => { throw Error(url); } }));
const get = vi.mocked(authenticatedGet);
const owner = { id: "a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const certificate = { id: "cert", organizationID: owner.id, subject: "Alpha signer", diagnostic: { severity: "OK", title: "Active" },
  pem: "fixture-pem", secret: "fixture-secret", signedReleases: [] };
beforeEach(() => { get.mockReset(); });

it("only queries the selected organization's requested view and strips raw material", async () => {
  get.mockResolvedValueOnce(Response.json([certificate])).mockResolvedValueOnce(Response.json([]));
  const result = await signingLists("ko", owner, "certificates");
  expect(get.mock.calls).toEqual([["/api/orgs/a1/signing/certificates"], ["/api/orgs/a1/signing/certificate-requests"]]);
  expect(result).toMatchObject({ value: { certificates: [{ subject: "Alpha signer" }], roots: [], requests: [] } });
  expect(JSON.stringify(result)).not.toContain("fixture-");
});

it("never loads owner approvals for members", async () => {
  get.mockResolvedValue(Response.json([certificate]));
  await signingLists("ja", { ...owner, role: "member" }, "certificates");
  expect(get).toHaveBeenCalledExactlyOnceWith("/api/orgs/a1/signing/certificates");
});

it("rejects mismatched identities without exposing certificate material", async () => {
  get.mockResolvedValueOnce(Response.json({ ...certificate, organizationID: "other" }));
  expect(await signingCertificate("en", owner, "cert")).toEqual({ status: 503 });
  expect(await signingCertificate("en", owner, "..")).toEqual({ status: 404 });
  expect(get).toHaveBeenCalledTimes(1);
});

it("does not fetch provenance after denial and redirects an expired session", async () => {
  get.mockResolvedValueOnce(new Response(null, { status: 403 })).mockResolvedValueOnce(new Response(null, { status: 401 }));
  expect(await releaseData("en", owner, "acme", "kit", "1.0.0")).toEqual({ status: 403 });
  expect(get).toHaveBeenCalledExactlyOnceWith("/api/orgs/a1/packages/acme/kit/releases/1.0.0/signature");
  await expect(signingLists("ko", owner, "trustRoots")).rejects.toThrow("/ko/login");
});

it("does not discard a valid signature if evidence is unavailable", async () => {
  get.mockResolvedValueOnce(Response.json({ publisherSignature: { present: true, signerSubject: "Alpha" },
    registryAttestation: { present: false }, extra: "fixture-secret" })).mockResolvedValueOnce(new Response(null, { status: 503 }));
  const result = await releaseData("en", owner, "acme", "kit", "1.0.0");
  expect(result).toMatchObject({ value: { signature: { publisherSignature: { signerSubject: "Alpha" } }, inventory: null } });
  expect(JSON.stringify(result)).not.toContain("fixture-secret");
});
