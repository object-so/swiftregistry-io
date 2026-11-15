import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { accountRequest } from "@/lib/api/account";
import { proveAccountWithPasskey } from "./account-passkeys";
import { loginWithPasskey } from "./passkeys";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const request = vi.mocked(accountRequest);
const intent = { id: "00000000-0000-4000-8000-000000000001", kind: "setPassword" as const, locale: "ko" as const };
const options = { challenge: "AQI", rpId: "console.example.com", userVerification: "required", allowCredentials: [{ type: "public-key", id: "AP8" }] };
function credential() {
  return { id: "AP8", rawId: new Uint8Array([0, 255]).buffer, type: "public-key", response: {
    clientDataJSON: new Uint8Array([1]).buffer, authenticatorData: new Uint8Array([2]).buffer,
    signature: new Uint8Array([3]).buffer, userHandle: null,
  }, getClientExtensionResults: () => ({}) } as unknown as PublicKeyCredential;
}
describe("current-account passkey proof", () => {
  const get = vi.fn();
  beforeEach(() => { request.mockReset(); get.mockReset(); vi.stubGlobal("navigator", { credentials: { get } }); });
  afterEach(() => { vi.unstubAllGlobals(); });
  it("decodes the actor-specific allowlist and submits proof without using login endpoints", async () => {
    request.mockResolvedValueOnce(options).mockResolvedValueOnce({ intentID: intent.id, expiresAt: "2030-01-01T00:00:00Z" });
    get.mockResolvedValueOnce(credential());
    const result = await proveAccountWithPasskey("ko", intent);
    const publicKey = get.mock.calls[0][0].publicKey;
    expect(new Uint8Array(publicKey.challenge)).toEqual(new Uint8Array([1, 2]));
    expect(new Uint8Array(publicKey.allowCredentials[0].id)).toEqual(new Uint8Array([0, 255]));
    expect(publicKey.userVerification).toBe("required");
    expect(request).toHaveBeenNthCalledWith(1, "ko", "/api/account/reauth/passkey/options", "POST", intent, undefined);
    expect(request).toHaveBeenNthCalledWith(2, "ko", "/api/account/reauth/passkey", "POST", {
      intentID: intent.id, credential: { id: "AP8", rawId: "AP8", type: "public-key", response: {
        clientDataJSON: "AQ", authenticatorData: "Ag", signature: "Aw", userHandle: null,
      }, clientExtensionResults: {} },
    }, undefined);
    expect(result.intentID).toBe(intent.id);
  });
  it("does not submit a canceled authenticator response", async () => {
    request.mockResolvedValueOnce(options); get.mockResolvedValueOnce(null);
    await expect(proveAccountWithPasskey("ko", intent)).rejects.toThrow("Credential request canceled");
    expect(request).toHaveBeenCalledTimes(1);
  });
  it("preserves the public login endpoint and serialized credential after extracting the shared browser ceremony", async () => {
    request.mockResolvedValueOnce(options).mockResolvedValueOnce(undefined);
    get.mockResolvedValueOnce(credential());
    await loginWithPasskey("en");
    expect(request).toHaveBeenNthCalledWith(1, "en", "/api/auth/passkey/options", "POST", {});
    expect(request.mock.calls[1].slice(0, 3)).toEqual(["en", "/api/auth/passkey", "POST"]);
    expect(request.mock.calls[1][3]).toMatchObject({ credential: { id: "AP8", response: { signature: "Aw", userHandle: null } } });
  });
  it("aborts before options and after an authenticator resolves without submitting stale proof", async () => {
    const before = new AbortController(); before.abort();
    await expect(proveAccountWithPasskey("ko", intent, before.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).not.toHaveBeenCalled();
    const pending = new AbortController(); request.mockResolvedValueOnce(options);
    get.mockImplementationOnce(async () => { pending.abort(); return credential(); });
    await expect(proveAccountWithPasskey("ko", intent, pending.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).toHaveBeenCalledTimes(1);
  });
  it("rejects a response for another form intent", async () => {
    request.mockResolvedValueOnce(options).mockResolvedValueOnce({ intentID: "different", expiresAt: "2030-01-01T00:00:00Z" });
    get.mockResolvedValueOnce(credential());
    await expect(proveAccountWithPasskey("ko", intent)).rejects.toThrow("Invalid action proof response");
  });
});
