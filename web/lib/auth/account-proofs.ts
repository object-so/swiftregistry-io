import type { components } from "@/lib/api/management";
import { accountRequest } from "@/lib/api/account";
import { socialAuthorizationURL, type SocialProvider } from "./social-login";

export type AccountIntent = components["schemas"]["AccountActionIntent"];
export type AccountProofReady = components["schemas"]["AccountActionReady"];
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function accountProofReady(value: unknown, intentID: string): AccountProofReady {
  const ready = value as Partial<AccountProofReady> | null;
  if (!ready || !uuid.test(intentID) || typeof ready.intentID !== "string" || !uuid.test(ready.intentID) ||
      ready.intentID.toLowerCase() !== intentID.toLowerCase() || typeof ready.expiresAt !== "string" ||
      !Number.isFinite(Date.parse(ready.expiresAt))) throw new Error("Invalid action proof response");
  return { intentID, expiresAt: ready.expiresAt };
}

export async function readAccountProof(locale: string, userID: string, intent: AccountIntent, signal?: AbortSignal) {
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, "/api/account/reauth/status", "POST", intent, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  return accountProofReady(response, intent.id);
}

export async function proveAccountWithPassword(locale: string, userID: string, request: components["schemas"]["AccountPasswordProofRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, "/api/account/reauth/password", "POST", request, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  return accountProofReady(response, request.intent.id);
}

export async function finishAccountSocialMFA(locale: string, userID: string, request: components["schemas"]["AccountMFAProofRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, "/api/account/reauth/mfa", "POST", request, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  return accountProofReady(response, request.intentID);
}

export async function startAccountSocialVerification(locale: string, userID: string, provider: SocialProvider, intent: AccountIntent, origin: string, signal?: AbortSignal) {
  if (provider !== "github" && provider !== "google") throw new Error("Invalid social provider");
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, `/api/account/reauth/social/${provider}`, "POST", intent, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  return socialAuthorizationURL(provider, response, origin, "account");
}

export async function startAccountSSOVerification(locale: string, userID: string, identityID: string, intent: AccountIntent, signal?: AbortSignal) {
  if (!uuid.test(identityID)) throw new Error("Invalid SSO identity");
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, `/api/account/reauth/sso/${identityID}`, "POST", intent, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  const ready = accountProofReady(response, intent.id);
  const value = response as Partial<components["schemas"]["AccountSSOAuthorization"]>;
  if ((value.protocolKind !== "oidc" && value.protocolKind !== "saml") ||
      typeof value.authorizationURL !== "string" || value.authorizationURL.length > 8192) throw new Error("Invalid SSO authorization");
  // The server validates the organization's configured IdP; it is not a fixed social-provider host.
  const url = new URL(value.authorizationURL);
  if (url.protocol !== "https:" || !url.hostname || url.username || url.password || url.hash) throw new Error("Invalid SSO authorization");
  return { ...ready, authorizationURL: url.href };
}

export async function startAccountConnection(locale: string, userID: string, intent: AccountIntent, origin: string, signal?: AbortSignal) {
  const provider = intent.target;
  if (intent.kind !== "link" || (provider !== "github" && provider !== "google")) throw new Error("Invalid connection intent");
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, `/api/account/connections/${provider}/start`, "POST", intent, { signal, expectedUserID: userID });
  signal?.throwIfAborted();
  return socialAuthorizationURL(provider, response, origin, "account");
}

export async function changeAccountPassword(locale: string, userID: string, request: components["schemas"]["AccountPasswordChangeRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  await accountRequest(locale, "/api/account/password", "POST", request, { signal, expectedUserID: userID });
}

export async function removeAccountPasskey(locale: string, userID: string, intent: AccountIntent, signal?: AbortSignal) {
  if (intent.kind !== "removePasskey" || typeof intent.target !== "string" ||
      !uuid.test(intent.target)) throw new Error("Invalid passkey removal intent");
  signal?.throwIfAborted();
  await accountRequest(locale, `/api/account/passkeys/${intent.target}`, "DELETE", { intentID: intent.id }, { signal, expectedUserID: userID });
}
