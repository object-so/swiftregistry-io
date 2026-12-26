import { beforeEach, expect, it, vi } from "vitest";
import { authenticatedGet } from "@/lib/auth/session";
import { initialObservation, initialPackage, initialPackages } from "./initial-dashboard";

vi.mock("@/lib/auth/session", () => ({ authenticatedGet: vi.fn() }));
vi.mock("next/navigation", () => ({ redirect: (path: string) => { throw Error(path); } }));
const read = vi.mocked(authenticatedGet);
const owner = { id: "a1", role: "owner" as const, name: "Alpha", slug: "alpha" };
beforeEach(() => { read.mockReset(); });

it("never sends creation secrets into the initial webhook document", async () => {
  const row = { id: "one", enabled: true, events: ["release.published"], url: "https://example.invalid", failureCount: 0 };
  read.mockResolvedValue(Response.json([{ ...row, secret: "synthetic-only", extra: "unexpected" }]));
  expect(await initialObservation("en", owner, "webhooks")).toEqual([row]);
  expect(read).toHaveBeenCalledExactlyOnceWith("/api/orgs/a1/webhooks");
});

it.each(["security", "webhooks"] as const)("does not read %s for a non-owner", async screen => {
  expect(await initialObservation("en", { ...owner, role: "member" }, screen)).toBeNull();
  expect(read).not.toHaveBeenCalled();
});

it("does not turn expired sessions or denied reads into empty packages", async () => {
  read.mockResolvedValueOnce(new Response(null, { status: 401 })).mockResolvedValueOnce(new Response(null, { status: 403 }));
  await expect(initialPackages("ja", owner)).rejects.toThrow("/ja/login");
  expect(await initialPackages("en", owner)).toBeNull();
});

it("rejects unsafe path segments and limits package data to display fields", async () => {
  for (const name of ["..", ".", "x/y", "%2e%2e", "a?b", "x#y"]) {
    expect(await initialPackage("en", owner, "acme", name)).toBeNull();
  }
  expect(read).not.toHaveBeenCalled();
  const version = { version: "1.0.0", signed: true, isYanked: false };
  const row = { scope: "acme", name: "kit", visibility: "private" };
  read.mockResolvedValue(Response.json({ ...row, extra: "hidden", versions: [{ ...version, extra: "hidden" }] }));
  expect(await initialPackage("en", owner, "acme", "kit")).toEqual({ ...row, versions: [version] });
  expect(read).toHaveBeenCalledExactlyOnceWith("/api/orgs/a1/packages/acme/kit");
});

it("never serializes service credentials or grants for an unrelated organization", async () => {
  const { tokenChoices, initialGrants } = await import("./initial-dashboard");
  const pkg = { id: "one", scope: "acme", name: "kit" };
  const account = { id: "bot", name: "CI", disabled: false };
  read.mockResolvedValueOnce(Response.json([{ ...pkg, extra: "hidden" }]))
    .mockResolvedValueOnce(Response.json([{ ...account, credentials: ["hidden"], token: "hidden" }]));
  expect(await tokenChoices("ko", owner)).toEqual({ packages: [pkg], accounts: [account] });
  expect(await initialGrants("ko", { ...owner, role: "member" }, "acme", "kit")).toBeUndefined();
  expect(read.mock.calls).toEqual([["/api/orgs/a1/packages"], ["/api/orgs/a1/service-accounts"]]);
});
