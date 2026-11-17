import { beforeEach, describe, expect, it, vi } from "vitest";
import { accountRequest } from "@/lib/api/account";
import { accountProofReady, readAccountProof, finishAccountSocialMFA, proveAccountWithPassword, startAccountConnection,
  startAccountSocialVerification, startAccountSSOVerification, changeAccountPassword, removeAccountPasskey, type AccountIntent } from "./account-proofs";
import type { SocialProvider } from "./social-login";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const request = vi.mocked(accountRequest);
const userID = "abcdefab-abcd-4abc-8abc-abcdefabcdef";
const origin = "https://console.fixture.invalid";
const intent = { id: "00000000-0000-4000-8000-000000000001", kind: "link", target: "google", locale: "ko" } as const;
const ready = { intentID: intent.id, expiresAt: "2030-01-01T00:00:00Z" };
function authorization(provider: SocialProvider) {
  const url = new URL(provider === "github" ? "https://github.com/login/oauth/authorize" : "https://accounts.google.com/o/oauth2/v2/auth");
  url.search = new URLSearchParams({ client_id: "fixture-client", response_type: "code",
    redirect_uri: `${origin}/api/auth/social/${provider}/callback`, scope: provider === "github" ? "read:user user:email" : "openid email",
    state: "fixture-state", nonce: "n".repeat(43), code_challenge: "c".repeat(43), code_challenge_method: "S256", prompt: "select_account" }).toString();
  return { authorizationURL: url.toString() };
}

describe("account action verification requests", () => {
  beforeEach(() => { request.mockReset(); });

  it("binds password verification to the action and returns only public proof metadata", async () => {
    const body = { intent, currentPassword: "fixture-password", code: "123456" };
    request.mockResolvedValueOnce({ ...ready, proof: "must-not-be-forwarded" });
    expect(await proveAccountWithPassword("ko", userID, body)).toEqual(ready);
    expect(request).toHaveBeenCalledWith("ko", "/api/account/reauth/password", "POST", body, { signal: undefined, expectedUserID: userID });
  });

  it("uses the account MFA endpoint and preserves alphanumeric recovery codes", async () => {
    const body = { intentID: intent.id, recoveryCode: "alpha-beta-fixture" };
    request.mockResolvedValueOnce(ready);
    expect(await finishAccountSocialMFA("ja", userID, body)).toEqual(ready);
    expect(request).toHaveBeenCalledWith("ja", "/api/account/reauth/mfa", "POST", body, { signal: undefined, expectedUserID: userID });
  });

  it("reads existing proof metadata for the exact action without returning any token", async () => {
    request.mockResolvedValueOnce({ ...ready, proof: "never-forward" });
    expect(await readAccountProof("ko", userID, intent)).toEqual(ready);
    expect(request).toHaveBeenCalledWith("ko", "/api/account/reauth/status", "POST", intent, { signal: undefined, expectedUserID: userID });
  });

  it("rejects incomplete or cross-intent readiness responses", () => {
    for (const response of [null, {}, { ...ready, intentID: "other" }, { ...ready, expiresAt: "not-a-date" },
      { ...ready, expiresAt: null }, { ...ready, expiresAt: 123 }]) {
      expect(() => accountProofReady(response, intent.id)).toThrow("Invalid action proof response");
    }
  });

  it("matches UUID intent identifiers across Swift and browser letter casing", () => {
    const id = "abcdefab-abcd-4abc-8abc-abcdefabcdef";
    expect(accountProofReady({ ...ready, intentID: id.toUpperCase() }, id)).toEqual({ ...ready, intentID: id });
    expect(accountProofReady({ ...ready, intentID: id }, id.toUpperCase())).toEqual({ ...ready, intentID: id.toUpperCase() });
    expect(() => accountProofReady({ ...ready, intentID: "NOT-A-UUID" }, "not-a-uuid")).toThrow("Invalid action proof response");
  });

  it("keeps existing-provider verification separate from new-provider connection", async () => {
    const current = authorization("github"), target = authorization("google");
    request.mockResolvedValueOnce(current).mockResolvedValueOnce(target);
    expect(await startAccountSocialVerification("ko", userID, "github", intent, origin)).toBe(current.authorizationURL);
    expect(await startAccountConnection("ko", userID, intent, origin)).toBe(target.authorizationURL);
    expect(request).toHaveBeenNthCalledWith(1, "ko", "/api/account/reauth/social/github", "POST", intent, { signal: undefined, expectedUserID: userID });
    expect(request).toHaveBeenNthCalledWith(2, "ko", "/api/account/connections/google/start", "POST", intent, { signal: undefined, expectedUserID: userID });
  });

  it.each(["github", "google"] as const)("accepts only the bounded %s account authorization URL", async provider => {
    const response = authorization(provider), connection = { ...intent, target: provider };
    request.mockResolvedValueOnce(response);
    expect(await startAccountConnection("en", userID, connection, origin)).toBe(response.authorizationURL);
    const unsafe = { authorizationURL: "https://attacker.invalid/callback" };
    request.mockResolvedValueOnce(unsafe);
    await expect(startAccountSocialVerification("en", userID, provider, intent, origin)).rejects.toThrow("Invalid social authorization");
  });

  it("rejects invalid provider and non-link intents before issuing a request", async () => {
    await expect(startAccountSocialVerification("ko", userID, "operator" as SocialProvider, intent, origin)).rejects.toThrow("Invalid social provider");
    for (const invalid of [{ ...intent, target: "github/../other" }, { ...intent, kind: "removePassword", target: null }]) {
      await expect(startAccountConnection("ko", userID, invalid as unknown as AccountIntent, origin)).rejects.toThrow("Invalid connection intent");
    }
    expect(request).not.toHaveBeenCalled();
  });

  it.each(["oidc", "saml"])("starts %s reauthentication for the exact linked SSO identity", async protocolKind => {
    const authorizationURL = "https://idp.fixture.invalid/authorize?state=fixture";
    request.mockResolvedValueOnce({ ...ready, protocolKind, authorizationURL, proof: "never-return" });
    expect(await startAccountSSOVerification("ko", userID, intent.id, intent)).toEqual({ ...ready, authorizationURL });
    expect(request).toHaveBeenCalledWith("ko", `/api/account/reauth/sso/${intent.id}`, "POST", intent, { signal: undefined, expectedUserID: userID });
  });

  it("rejects invalid SSO identities and unsafe or cross-intent responses", async () => {
    await expect(startAccountSSOVerification("ko", userID, "../other", intent)).rejects.toThrow("Invalid SSO identity");
    expect(request).not.toHaveBeenCalled();
    for (const authorizationURL of ["http://idp.fixture.invalid", "javascript:alert(1)", "https://user:password@idp.fixture.invalid/", "https://idp.fixture.invalid/#token", "x".repeat(8193)]) {
      request.mockResolvedValueOnce({ ...ready, protocolKind: "oidc", authorizationURL });
      await expect(startAccountSSOVerification("ko", userID, intent.id, intent)).rejects.toThrow();
    }
    request.mockResolvedValueOnce({ ...ready, protocolKind: "other", authorizationURL: "https://idp.fixture.invalid/" });
    await expect(startAccountSSOVerification("ko", userID, intent.id, intent)).rejects.toThrow("Invalid SSO authorization");
    request.mockResolvedValueOnce({ ...ready, intentID: "other", protocolKind: "oidc", authorizationURL: "https://idp.fixture.invalid/" });
    await expect(startAccountSSOVerification("ko", userID, intent.id, intent)).rejects.toThrow("Invalid action proof response");
  });

  it("does not return an SSO authorization after cancellation", async () => {
    const controller = new AbortController();
    request.mockImplementationOnce(async () => { controller.abort(); return { ...ready, protocolKind: "oidc", authorizationURL: "https://idp.fixture.invalid/" }; });
    await expect(startAccountSSOVerification("ko", userID, intent.id, intent, controller.signal)).rejects.toMatchObject({ name: "AbortError" });
  });

  it("does not return an authorization URL after cancellation or issue a canceled request", async () => {
    const before = new AbortController(); before.abort();
    await expect(startAccountConnection("ko", userID, intent, origin, before.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).not.toHaveBeenCalled();
    const pending = new AbortController();
    request.mockImplementationOnce(async () => { pending.abort(); return authorization("google"); });
    await expect(startAccountConnection("ko", userID, intent, origin, pending.signal)).rejects.toMatchObject({ name: "AbortError" });
    expect(request).toHaveBeenCalledWith("ko", "/api/account/connections/google/start", "POST", intent, { signal: pending.signal, expectedUserID: userID });
  });

  it("changes a password or removes a key with the exact proof intent, without a password fallback", async () => {
    request.mockResolvedValue(undefined);
    await changeAccountPassword("ko", userID, {intentID:intent.id,new:"new-password-fixture"});
    expect(request).toHaveBeenNthCalledWith(1,"ko","/api/account/password","POST",{intentID:intent.id,new:"new-password-fixture"}, { signal: undefined, expectedUserID: userID });
    const removal = {...intent,kind:"removePasskey" as const,target:"00000000-0000-4000-8000-000000000002"};
    await removeAccountPasskey("ja", userID, removal);
    expect(request).toHaveBeenNthCalledWith(2,"ja",`/api/account/passkeys/${removal.target}`,"DELETE",{intentID:intent.id}, { signal: undefined, expectedUserID: userID });
    for (const invalid of [intent,{...removal,target:"../other"}]) {
      await expect(removeAccountPasskey("ko", userID, invalid as unknown as AccountIntent)).rejects.toThrow("Invalid passkey removal intent");
    }
    expect(request).toHaveBeenCalledTimes(2);
  });
});
