import { ApiError, resolveManagementBaseUrl } from "./client";

/** Dashboard mutations share the same signed CSRF handshake as the generated client. */
export async function accountRequest<T = void>(locale: string, path: string, method = "GET", body?: unknown, signal?: AbortSignal): Promise<T> {
  signal?.throwIfAborted();
  const base = resolveManagementBaseUrl();
  const headers: Record<string, string> = { "Accept-Language": locale };
  if (method !== "GET") {
    const csrf = await fetch(`${base}/api/auth/csrf`, { credentials: "include", cache: "no-store", ...(signal ? { signal } : {}) });
    if (!csrf.ok) throw new ApiError(csrf.status, undefined);
    const data = await csrf.json() as { token?: unknown };
    if (typeof data.token !== "string" || !/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/.test(data.token)) throw new Error("Invalid CSRF token");
    headers["X-CSRF-Token"] = data.token;
    headers["Content-Type"] = "application/json";
  }
  signal?.throwIfAborted();
  const response = await fetch(`${base}${path}`, { method, headers, credentials: "include", cache: "no-store", body: body === undefined ? undefined : JSON.stringify(body), ...(signal ? { signal } : {}) });
  if (!response.ok) throw new ApiError(response.status, await response.json().catch(() => undefined));
  if (response.status === 204 || response.headers.get("content-length") === "0") return undefined as T;
  const text = await response.text();
  return (text ? JSON.parse(text) : undefined) as T;
}

export interface Invitation { id: string; email: string; role: string; expiresAt: string }
export interface AccountStatus {
  totpEnabled: boolean;
  hasPassword: boolean;
  passkeys: { id: string; name: string; createdAt: string; lastUsedAt?: string | null }[];
}
