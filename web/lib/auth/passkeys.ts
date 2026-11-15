import { accountRequest } from "@/lib/api/account";

export function decodeBase64URL(value: string): ArrayBuffer {
  const bytes = Uint8Array.from(atob(value.replace(/-/g, "+").replace(/_/g, "/") + "=".repeat((4 - value.length % 4) % 4)), c => c.charCodeAt(0));
  return bytes.buffer;
}
export function encodeBase64URL(value: ArrayBuffer): string {
  return btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
export interface CreationJSON extends Omit<PublicKeyCredentialCreationOptions, "challenge" | "user" | "excludeCredentials"> {
  challenge: string;
  user: Omit<PublicKeyCredentialUserEntity, "id"> & { id: string };
  excludeCredentials?: { type: "public-key"; id: string }[];
}
export interface RequestJSON extends Omit<PublicKeyCredentialRequestOptions, "challenge" | "allowCredentials"> {
  challenge: string;
  allowCredentials?: { type: "public-key"; id: string; transports?: AuthenticatorTransport[] }[];
}

export async function registerPasskey(locale: string, name: string, currentPassword: string): Promise<void> {
  const options = await accountRequest<CreationJSON>(locale, "/api/account/passkeys/options", "POST", { currentPassword });
  await accountRequest(locale, "/api/account/passkeys", "POST", { name, currentPassword, credential: await requestPasskeyCreation(options) });
}

export async function requestPasskeyCreation(options: CreationJSON, signal?: AbortSignal) {
  signal?.throwIfAborted();
  const credential = await navigator.credentials.create({ publicKey: {
    ...options, challenge: decodeBase64URL(options.challenge), user: { ...options.user, id: decodeBase64URL(options.user.id) },
    excludeCredentials: options.excludeCredentials?.map(item => ({ ...item, id: decodeBase64URL(item.id) })),
  }, ...(signal ? { signal } : {}) }) as PublicKeyCredential | null;
  signal?.throwIfAborted();
  if (!credential) throw new Error("Credential creation canceled");
  const response = credential.response as AuthenticatorAttestationResponse;
  return {
    id: credential.id, rawId: encodeBase64URL(credential.rawId), type: credential.type,
    response: { clientDataJSON: encodeBase64URL(response.clientDataJSON), attestationObject: encodeBase64URL(response.attestationObject), transports: response.getTransports?.() ?? [] },
    clientExtensionResults: credential.getClientExtensionResults(),
  };
}
export async function loginWithPasskey(locale: string): Promise<void> {
  const options = await accountRequest<RequestJSON>(locale, "/api/auth/passkey/options", "POST", {});
  await accountRequest(locale, "/api/auth/passkey", "POST", { credential: await requestPasskeyAssertion(options) });
}

export async function requestPasskeyAssertion(options: RequestJSON, signal?: AbortSignal) {
  signal?.throwIfAborted();
  const { allowCredentials, ...request } = options;
  const credential = await navigator.credentials.get({ publicKey: {
    ...request, challenge: decodeBase64URL(options.challenge),
    ...(allowCredentials ? { allowCredentials: allowCredentials.map(item => ({ ...item, id: decodeBase64URL(item.id) })) } : {}),
  }, ...(signal ? { signal } : {}) }) as PublicKeyCredential | null;
  signal?.throwIfAborted();
  if (!credential) throw new Error("Credential request canceled");
  const response = credential.response as AuthenticatorAssertionResponse;
  return {
    id: credential.id, rawId: encodeBase64URL(credential.rawId), type: credential.type,
    response: { clientDataJSON: encodeBase64URL(response.clientDataJSON), authenticatorData: encodeBase64URL(response.authenticatorData), signature: encodeBase64URL(response.signature), userHandle: response.userHandle ? encodeBase64URL(response.userHandle) : null },
    clientExtensionResults: credential.getClientExtensionResults(),
  };
}

export function loginReturnPath(locale: string, value: string | null, fragment = ""): string {
  // Tokens remain a real URL fragment even on the login page, never an encoded query value.
  const token = new URLSearchParams(fragment.replace(/^#/, "")).get("token");
  return value === `/${locale}/invite` && token && /^[A-Za-z0-9_-]{1,256}$/.test(token)
    ? `/${locale}/invite#token=${token}` : `/${locale}/dashboard`;
}
