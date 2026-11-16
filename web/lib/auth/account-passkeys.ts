import { accountRequest } from "@/lib/api/account";
import { requestPasskeyAssertion, requestPasskeyCreation, type RequestJSON, type CreationJSON } from "./passkeys";
import { accountProofReady, type AccountIntent } from "./account-proofs";

export async function proveAccountWithPasskey(locale: string, intent: AccountIntent, signal?: AbortSignal) {
  signal?.throwIfAborted();
  const options = await accountRequest<RequestJSON>(locale, "/api/account/reauth/passkey/options", "POST", intent, signal);
  const credential = await requestPasskeyAssertion(options, signal);
  signal?.throwIfAborted();
  const ready = await accountRequest<unknown>(locale,
    "/api/account/reauth/passkey", "POST", { intentID: intent.id, credential }, signal);
  signal?.throwIfAborted();
  return accountProofReady(ready, intent.id);
}

export async function registerAccountPasskey(locale: string, intent: AccountIntent, name: string, signal?: AbortSignal) {
  if (intent.kind !== "registerPasskey") throw new Error("Invalid passkey registration intent");
  signal?.throwIfAborted();
  const options = await accountRequest<CreationJSON>(locale, "/api/account/passkeys/options", "POST", intent, signal);
  const credential = await requestPasskeyCreation(options, signal);
  signal?.throwIfAborted();
  await accountRequest(locale, "/api/account/passkeys", "POST", { intentID: intent.id, name, credential }, signal);
}
