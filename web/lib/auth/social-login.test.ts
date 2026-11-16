import { describe, expect, it } from "vitest";
import { socialAuthorizationURL, socialLoginState, socialProviders, type SocialProvider } from "./social-login";

const origin = "https://console.fixture.invalid";
function authorization(provider: SocialProvider) {
  const url = new URL(provider === "github" ? "https://github.com/login/oauth/authorize" : "https://accounts.google.com/o/oauth2/v2/auth");
  url.search = new URLSearchParams({ client_id: "fixture-client", redirect_uri: `${origin}/api/auth/social/${provider}/callback`,
    response_type: "code", scope: provider === "github" ? "read:user user:email" : "openid email", state: "fixture-state",
    code_challenge: "c".repeat(43), code_challenge_method: "S256", ...(provider === "google" ? { nonce: "n".repeat(43) } : {}) }).toString();
  return url;
}

describe("social login response boundaries", () => {
  it("uses only known status values without reflecting callback input", () => {
    for (const value of ["failed", "canceled", "totp"] as const) expect(socialLoginState(value)).toBe(value);
    for (const value of [null, undefined, ["totp"], "provider-error-secret", {}]) expect(socialLoginState(value)).toBeNull();
  });

  it("accepts only unique enabled providers", () => {
    expect(socialProviders({ providers: [] })).toEqual([]);
    expect(socialProviders({ providers: ["github", "google"] })).toEqual(["github", "google"]);
    for (const value of [null, {}, { providers: "github" }, { providers: ["github", "github"] }, { providers: ["operator"] }]) {
      expect(() => socialProviders(value)).toThrow();
    }
    expect(() => socialAuthorizationURL("operator" as SocialProvider, { authorizationURL: authorization("google").toString() }, origin)).toThrow();
  });

  it.each(["github", "google"] as const)("accepts the bounded %s authorization-code contract", provider => {
    const url = authorization(provider);
    expect(socialAuthorizationURL(provider, { authorizationURL: url.toString() }, origin)).toBe(url.toString());
  });

  it.each(["javascript:alert(1)", "http://github.com/login/oauth/authorize", "https://github.com.attacker.invalid/login/oauth/authorize"])("rejects unsafe destinations: %s", url => {
    expect(() => socialAuthorizationURL("github", { authorizationURL: url }, origin)).toThrow();
  });

  it("rejects credentials, fragments, wrong callbacks and excessive scopes", () => {
    const cases: ((url: URL) => void)[] = [
      url => { url.username = "user"; }, url => { url.hash = "token=fixture"; },
      url => { url.searchParams.set("redirect_uri", "https://attacker.invalid/callback"); },
      url => { url.searchParams.set("scope", "read:user user:email repo"); },
      url => { url.searchParams.set("response_type", "token"); },
      url => { url.searchParams.set("code_challenge_method", "plain"); },
      url => { url.searchParams.set("code_challenge", "short"); },
      url => { url.searchParams.set("code_verifier", "must-not-leak"); },
      url => { url.searchParams.set("client_secret", "must-not-leak"); },
      url => { url.searchParams.append("state", "duplicate"); },
      url => { url.searchParams.delete("state"); },
    ];
    for (const mutate of cases) {
      const url = authorization("github"); mutate(url);
      expect(() => socialAuthorizationURL("github", { authorizationURL: url.toString() }, origin)).toThrow();
    }
    const google = authorization("google"); google.searchParams.delete("nonce");
    expect(() => socialAuthorizationURL("google", { authorizationURL: google.toString() }, origin)).toThrow();
  });

  it.each(["github", "google"] as const)("keeps %s account authorization distinct from login", provider => {
    const url = authorization(provider);
    url.searchParams.set("nonce", "n".repeat(43)); url.searchParams.set("prompt", "select_account");
    const value = { authorizationURL: url.toString() };
    expect(socialAuthorizationURL(provider, value, origin, "account")).toBe(url.toString());
    expect(() => socialAuthorizationURL(provider, value, origin)).toThrow();
    for (const mutate of [
      (candidate: URL) => candidate.searchParams.delete("nonce"),
      (candidate: URL) => candidate.searchParams.set("prompt", "none"),
      (candidate: URL) => candidate.searchParams.append("prompt", "select_account"),
      (candidate: URL) => candidate.searchParams.set("redirect_uri", `${origin}/api/account/callback`),
    ]) {
      const invalid = new URL(url); mutate(invalid);
      expect(() => socialAuthorizationURL(provider, { authorizationURL: invalid.toString() }, origin, "account")).toThrow();
    }
  });
});
