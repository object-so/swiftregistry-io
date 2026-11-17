import { afterEach, describe, expect, it, vi } from "vitest";
import { accountRequest } from "./account";

const token = "fixture-nonce-012345678901234567890123456789." + "a".repeat(64);
const userID = "abcdefab-abcd-4abc-8abc-abcdefabcdef";
describe("account request cancellation", () => {
  afterEach(() => { vi.unstubAllGlobals(); });
  it("passes the same signal through CSRF and the protected mutation", async () => {
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => ({ token }) })
      .mockResolvedValueOnce(new Response(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    const controller = new AbortController();
    await accountRequest("ja", "/api/account/password", "DELETE", { intentID: "intent" }, { signal: controller.signal, expectedUserID: userID });
    expect(fetch).toHaveBeenCalledTimes(2);
    expect(fetch.mock.calls[0][1].signal).toBe(controller.signal);
    expect(fetch.mock.calls[1][1]).toMatchObject({ signal: controller.signal, credentials: "include", cache: "no-store",
      headers: { "X-CSRF-Token": token, "Content-Type": "application/json", "Accept-Language": "ja", "X-Account-User-ID": userID } });
  });
  it("does not start a mutation when cancellation occurs during CSRF decoding", async () => {
    const controller = new AbortController();
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => { controller.abort(); return { token }; } });
    vi.stubGlobal("fetch", fetch);
    await expect(accountRequest("ko", "/api/account/password", "DELETE", {}, { signal: controller.signal, expectedUserID: userID })).rejects.toMatchObject({ name: "AbortError" });
    expect(fetch).toHaveBeenCalledTimes(1);
  });
  it("preserves the existing fetch shape when no cancellation signal is supplied", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(new Response("{}", { status: 200 })); vi.stubGlobal("fetch", fetch);
    await accountRequest("en", "/api/account");
    expect(fetch.mock.calls[0][1]).not.toHaveProperty("signal");
  });
  it("rejects missing or invalid account context before fetching fresh credentials", async () => {
    const fetch = vi.fn(); vi.stubGlobal("fetch", fetch);
    for (const path of ["/api/account", "/api/account?view=settings", "/api/account/password"]) {
      await expect(accountRequest("en", path, "DELETE", {})).rejects.toThrow("Missing account context");
    }
    for (const expectedUserID of ["", "not-an-id", userID + "," + userID, " " + userID]) {
      await expect(accountRequest("en", "/api/account", "PATCH", {}, { expectedUserID })).rejects.toThrow("Invalid account context");
    }
    expect(fetch).not.toHaveBeenCalled();
  });
  it("retains the displayed subject across the CSRF await instead of adopting a changed context", async () => {
    const options = { expectedUserID: userID };
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => {
      options.expectedUserID = "00000000-0000-4000-8000-000000000002"; return { token };
    } }).mockResolvedValueOnce(new Response(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    await accountRequest("en", "/api/account", "PATCH", { name: "Intended actor" }, options);
    expect(fetch.mock.calls[1][1].headers["X-Account-User-ID"]).toBe(userID);
  });
});
