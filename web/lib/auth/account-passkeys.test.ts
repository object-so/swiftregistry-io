import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { accountRequest } from "@/lib/api/account";
import { proveAccountWithPasskey, registerAccountPasskey } from "./account-passkeys";
import { loginWithPasskey } from "./passkeys";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const request = vi.mocked(accountRequest);
const userID = "abcdefab-abcd-4abc-8abc-abcdefabcdef";
const intent = { id: "00000000-0000-4000-8000-000000000001", kind: "setPassword" as const, locale: "ko" as const };
const options = { challenge: "AQI", rpId: "console.example.com", userVerification: "required", allowCredentials: [{ type: "public-key", id: "AP8" }] };
function credential() {
  return { id: "AP8", rawId: new Uint8Array([0, 255]).buffer, type: "public-key", response: {
    clientDataJSON: new Uint8Array([1]).buffer, authenticatorData: new Uint8Array([2]).buffer,
    signature: new Uint8Array([3]).buffer, userHandle: null,
  }, getClientExtensionResults: () => ({}) } as unknown as PublicKeyCredential;
}
const creationOptions = { challenge: "AQI", rp: {id:"console.example.com",name:"Swift Registry"},
  user: {id:"AP8",name:"fixture@example.test",displayName:"Fixture"}, pubKeyCredParams:[{type:"public-key",alg:-7}],
  authenticatorSelection:{residentKey:"required",userVerification:"required"}, excludeCredentials:[{type:"public-key",id:"AQM"}] };
function createdCredential() {
  return { id:"AP8",rawId:new Uint8Array([0,255]).buffer,type:"public-key",response:{
    clientDataJSON:new Uint8Array([1]).buffer,attestationObject:new Uint8Array([2]).buffer,getTransports:()=>["internal"]
  },getClientExtensionResults:()=>({}) } as unknown as PublicKeyCredential;
}
describe("current-account passkey proof", () => {
  const get = vi.fn(), create = vi.fn();
  beforeEach(() => { request.mockReset(); get.mockReset(); create.mockReset(); vi.stubGlobal("navigator", { credentials: { get, create } }); });
  afterEach(() => { vi.unstubAllGlobals(); });
  it("decodes the actor-specific allowlist and submits proof without using login endpoints", async () => {
    request.mockResolvedValueOnce(options).mockResolvedValueOnce({ intentID: intent.id, expiresAt: "2030-01-01T00:00:00Z" });
    get.mockResolvedValueOnce(credential());
    const result = await proveAccountWithPasskey("ko", userID, intent);
    const publicKey = get.mock.calls[0][0].publicKey;
    expect(new Uint8Array(publicKey.challenge)).toEqual(new Uint8Array([1, 2]));
    expect(new Uint8Array(publicKey.allowCredentials[0].id)).toEqual(new Uint8Array([0, 255]));
    expect(publicKey.userVerification).toBe("required");
    expect(request).toHaveBeenNthCalledWith(1, "ko", "/api/account/reauth/passkey/options", "POST", intent, { signal: undefined, expectedUserID: userID });
    expect(request).toHaveBeenNthCalledWith(2, "ko", "/api/account/reauth/passkey", "POST", {
      intentID: intent.id, credential: { id: "AP8", rawId: "AP8", type: "public-key", response: {
        clientDataJSON: "AQ", authenticatorData: "Ag", signature: "Aw", userHandle: null,
      }, clientExtensionResults: {} },
    }, { signal: undefined, expectedUserID: userID });
    expect(result.intentID).toBe(intent.id);
  });
  it("does not submit a canceled authenticator response", async () => {
    request.mockResolvedValueOnce(options); get.mockResolvedValueOnce(null);
    await expect(proveAccountWithPasskey("ko", userID, intent)).rejects.toThrow("Credential request canceled");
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
    await expect(proveAccountWithPasskey("ko", userID, intent, before.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).not.toHaveBeenCalled();
    const pending = new AbortController(); request.mockResolvedValueOnce(options);
    get.mockImplementationOnce(async () => { pending.abort(); return credential(); });
    await expect(proveAccountWithPasskey("ko", userID, intent, pending.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).toHaveBeenCalledTimes(1);
  });
  it("rejects a response for another form intent", async () => {
    request.mockResolvedValueOnce(options).mockResolvedValueOnce({ intentID: "different", expiresAt: "2030-01-01T00:00:00Z" });
    get.mockResolvedValueOnce(credential());
    await expect(proveAccountWithPasskey("ko", userID, intent)).rejects.toThrow("Invalid action proof response");
  });

  it("registers a new key using the existing proof without resending a password", async () => {
    const registration = {...intent,kind:"registerPasskey" as const};
    request.mockResolvedValueOnce(creationOptions).mockResolvedValueOnce(undefined); create.mockResolvedValueOnce(createdCredential());
    await registerAccountPasskey("ko", userID, registration,"New key");
    const publicKey = create.mock.calls[0][0].publicKey;
    expect(new Uint8Array(publicKey.user.id)).toEqual(new Uint8Array([0,255]));
    expect(new Uint8Array(publicKey.excludeCredentials[0].id)).toEqual(new Uint8Array([1,3]));
    expect(publicKey.authenticatorSelection.userVerification).toBe("required");
    expect(request).toHaveBeenNthCalledWith(1,"ko","/api/account/passkeys/options","POST",registration, { signal: undefined, expectedUserID: userID });
    expect(request).toHaveBeenNthCalledWith(2,"ko","/api/account/passkeys","POST",{intentID:intent.id,name:"New key",credential:{
      id:"AP8",rawId:"AP8",type:"public-key",response:{clientDataJSON:"AQ",attestationObject:"Ag",transports:["internal"]},clientExtensionResults:{}
    }}, { signal: undefined, expectedUserID: userID });
  });

  it("rejects a legacy password-only object before any registration request", async () => {
    const legacy = { currentPassword: "fixture-password" } as unknown as Parameters<typeof registerAccountPasskey>[2];
    await expect(registerAccountPasskey("en", userID, legacy, "Legacy key")).rejects.toThrow("Invalid passkey registration intent");
    expect(request).not.toHaveBeenCalled(); expect(create).not.toHaveBeenCalled();
  });

  it("does not register a canceled, aborted or cross-action creation", async () => {
    const registration = {...intent,kind:"registerPasskey" as const};
    await expect(registerAccountPasskey("ko", userID, intent,"Key")).rejects.toThrow("Invalid passkey registration intent");
    expect(request).not.toHaveBeenCalled();
    const aborted = new AbortController(); aborted.abort();
    await expect(registerAccountPasskey("ko", userID, registration,"Key",aborted.signal)).rejects.toMatchObject({name:"AbortError"});
    expect(request).not.toHaveBeenCalled();
    request.mockResolvedValueOnce(creationOptions); create.mockResolvedValueOnce(null);
    await expect(registerAccountPasskey("ko", userID, registration,"Key")).rejects.toThrow("Credential creation canceled");
    expect(request).toHaveBeenCalledTimes(1);
    request.mockReset(); const pending = new AbortController(); request.mockResolvedValueOnce(creationOptions);
    create.mockImplementationOnce(async()=>{pending.abort();return createdCredential();});
    await expect(registerAccountPasskey("ko", userID, registration,"Key",pending.signal)).rejects.toMatchObject({name:"AbortError"});
    expect(request).toHaveBeenCalledTimes(1); expect(create.mock.calls.at(-1)?.[0].signal).toBe(pending.signal);
  });
});
