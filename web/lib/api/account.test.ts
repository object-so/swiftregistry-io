import { afterEach, describe, expect, it, vi } from "vitest";
import { accountRequest } from "./account";

const token = "fixture-nonce-012345678901234567890123456789." + "a".repeat(64);
describe("account request cancellation", () => {
  afterEach(() => { vi.unstubAllGlobals(); });
  it("passes the same signal through CSRF and the protected mutation", async () => {
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => ({ token }) })
      .mockResolvedValueOnce(new Response(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    const controller = new AbortController();
    await accountRequest("ja", "/api/account/password", "DELETE", { intentID: "intent" }, controller.signal);
    expect(fetch).toHaveBeenCalledTimes(2);
    expect(fetch.mock.calls[0][1].signal).toBe(controller.signal);
    expect(fetch.mock.calls[1][1]).toMatchObject({ signal: controller.signal, credentials: "include", cache: "no-store",
      headers: { "X-CSRF-Token": token, "Content-Type": "application/json", "Accept-Language": "ja" } });
  });
  it("does not start a mutation when cancellation occurs during CSRF decoding", async () => {
    const controller = new AbortController();
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => { controller.abort(); return { token }; } });
    vi.stubGlobal("fetch", fetch);
    await expect(accountRequest("ko", "/api/account/password", "DELETE", {}, controller.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(fetch).toHaveBeenCalledTimes(1);
  });
  it("preserves the existing fetch shape when no cancellation signal is supplied", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(new Response("{}", { status: 200 })); vi.stubGlobal("fetch", fetch);
    await accountRequest("en", "/api/account");
    expect(fetch.mock.calls[0][1]).not.toHaveProperty("signal");
  });
});
