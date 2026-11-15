import type { components } from "@/lib/api/management";
import { accountRequest } from "@/lib/api/account";
import { socialAuthorizationURL, type SocialProvider } from "./social-login";

export type AccountIntent = components["schemas"]["AccountActionIntent"];
export type AccountProofReady = components["schemas"]["AccountActionReady"];

export function accountProofReady(value: unknown, intentID: string): AccountProofReady {
  const ready = value as Partial<AccountProofReady> | null;
  if (!ready || ready.intentID !== intentID || typeof ready.expiresAt !== "string" ||
      !Number.isFinite(Date.parse(ready.expiresAt))) throw new Error("Invalid action proof response");
  return { intentID: ready.intentID, expiresAt: ready.expiresAt };
}

export async function proveAccountWithPassword(locale: string, request: components["schemas"]["AccountPasswordProofRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, "/api/account/reauth/password", "POST", request, signal);
  signal?.throwIfAborted();
  return accountProofReady(response, request.intent.id);
}

export async function finishAccountSocialMFA(locale: string, request: components["schemas"]["AccountMFAProofRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, "/api/account/reauth/mfa", "POST", request, signal);
  signal?.throwIfAborted();
  return accountProofReady(response, request.intentID);
}

export async function startAccountSocialVerification(locale: string, provider: SocialProvider, intent: AccountIntent, origin: string, signal?: AbortSignal) {
  if (provider !== "github" && provider !== "google") throw new Error("Invalid social provider");
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, `/api/account/reauth/social/${provider}`, "POST", intent, signal);
  signal?.throwIfAborted();
  return socialAuthorizationURL(provider, response, origin, "account");
}

export async function startAccountConnection(locale: string, intent: AccountIntent, origin: string, signal?: AbortSignal) {
  const provider = intent.target;
  if (intent.kind !== "link" || (provider !== "github" && provider !== "google")) throw new Error("Invalid connection intent");
  signal?.throwIfAborted();
  const response = await accountRequest<unknown>(locale, `/api/account/connections/${provider}/start`, "POST", intent, signal);
  signal?.throwIfAborted();
  return socialAuthorizationURL(provider, response, origin, "account");
}

export async function changeAccountPassword(locale: string, request: components["schemas"]["AccountPasswordChangeRequest"], signal?: AbortSignal) {
  signal?.throwIfAborted();
  await accountRequest(locale, "/api/account/password", "POST", request, signal);
}

export async function removeAccountPasskey(locale: string, intent: AccountIntent, signal?: AbortSignal) {
  if (intent.kind !== "removePasskey" || typeof intent.target !== "string" ||
      !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(intent.target)) throw new Error("Invalid passkey removal intent");
  signal?.throwIfAborted();
  await accountRequest(locale, `/api/account/passkeys/${intent.target}`, "DELETE", { intentID: intent.id }, signal);
}
