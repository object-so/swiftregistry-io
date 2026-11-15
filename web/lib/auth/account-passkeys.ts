import { accountRequest } from "@/lib/api/account";
import { requestPasskeyAssertion, type RequestJSON } from "./passkeys";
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
