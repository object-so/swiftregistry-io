export type SocialProvider = "github" | "google";
export type SocialLoginState = "failed" | "canceled" | "totp";

export function socialLoginState(value: unknown): SocialLoginState | null {
  return value === "failed" || value === "canceled" || value === "totp" ? value : null;
}

export function socialProviders(value: unknown): SocialProvider[] {
  const providers = value && typeof value === "object" ? (value as { providers?: unknown }).providers : undefined;
  if (!Array.isArray(providers) || providers.length > 2 || new Set(providers).size !== providers.length ||
      providers.some(provider => provider !== "github" && provider !== "google")) throw new Error("Invalid social login capabilities");
  return providers as SocialProvider[];
}

export function socialAuthorizationURL(provider: SocialProvider, value: unknown, origin: string, purpose: "login" | "account" = "login"): string {
  if (provider !== "github" && provider !== "google") throw new Error("Invalid social provider");
  if (purpose !== "login" && purpose !== "account") throw new Error("Invalid social purpose");
  const account = purpose === "account";
  const raw = value && typeof value === "object" ? (value as { authorizationURL?: unknown }).authorizationURL : undefined;
  if (typeof raw !== "string" || raw.length > 8192) throw new Error("Invalid social authorization");
  const url = new URL(raw), expected = provider === "github"
    ? ["https://github.com", "/login/oauth/authorize"] : ["https://accounts.google.com", "/o/oauth2/v2/auth"];
  const required = ["client_id", "redirect_uri", "response_type", "scope", "state", "code_challenge", "code_challenge_method",
    ...(provider === "google" || account ? ["nonce"] : []), ...(account ? ["prompt"] : [])];
  if (url.origin !== expected[0] || url.pathname !== expected[1] || url.username || url.password || url.hash ||
      required.some(key => url.searchParams.getAll(key).length !== 1) ||
      Array.from(url.searchParams.keys()).some(key => !required.includes(key)) ||
      !url.searchParams.get("client_id") || url.searchParams.get("client_id")!.length > 256 ||
      url.searchParams.get("response_type") !== "code" || url.searchParams.get("code_challenge_method") !== "S256" ||
      (account && url.searchParams.get("prompt") !== "select_account") ||
      !/^[A-Za-z0-9_-]{1,256}$/.test(url.searchParams.get("state") ?? "") ||
      !/^[A-Za-z0-9_-]{43}$/.test(url.searchParams.get("code_challenge") ?? "") ||
      url.searchParams.get("redirect_uri") !== new URL(`/api/auth/social/${provider}/callback`, origin).toString()) {
    throw new Error("Invalid social authorization");
  }
  const scopes = url.searchParams.get("scope")!.split(/\s+/), allowed = provider === "github" ? ["read:user", "user:email"] : ["openid", "email"];
  if (scopes.length !== allowed.length || allowed.some(scope => !scopes.includes(scope)) ||
      ((provider === "google" || account) && !/^[A-Za-z0-9._~-]{43,128}$/.test(url.searchParams.get("nonce") ?? ""))) {
    throw new Error("Invalid social authorization");
  }
  return url.toString();
}
