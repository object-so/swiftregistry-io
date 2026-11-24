import { ApiError } from "./client";
import type { components, operations, paths } from "./management";

export type OperatorMe = components["schemas"]["OperatorMe"];
export type OperatorAction = components["schemas"]["OperatorAction"];
export type OperatorAuditSearch = Pick<NonNullable<operations["listOperatorAudit"]["parameters"]["query"]>, "action" | "subjectID">;
export type OperatorPath = Extract<keyof paths, `/api/operator/auth/${string}`>;

const methods: Record<OperatorPath, "GET" | "POST"> = {
  "/api/operator/auth/csrf": "GET",
  "/api/operator/auth/me": "GET",
  "/api/operator/auth/audit": "GET",
  "/api/operator/auth/release": "POST",
  "/api/operator/auth/payment": "POST",
  "/api/operator/auth/payment/reconcile": "POST",
  "/api/operator/auth/passkey/options": "POST",
  "/api/operator/auth/passkey": "POST",
  "/api/operator/auth/invitation/verify": "POST",
  "/api/operator/auth/invitation/complete": "POST",
  "/api/operator/auth/logout": "POST",
  "/api/operator/auth/action/options": "POST",
  "/api/operator/auth/action": "POST",
};

/** Browser-only: never borrow the customer API base, CSRF audience or displayed identity. */
export async function operatorRequest<T = void>(locale: string, path: OperatorPath, method: "GET" | "POST" = "GET", body?: unknown,
  options?: { signal?: AbortSignal; expectedOperatorID?: string; auditSearch?: OperatorAuditSearch }): Promise<T> {
  const { signal, expectedOperatorID, auditSearch } = options ?? {};
  signal?.throwIfAborted();
  if (!Object.hasOwn(methods, path) || methods[path] !== method || (method === "GET" && body !== undefined)) {
    throw new Error("Invalid operator request");
  }
  if (auditSearch && path !== "/api/operator/auth/audit") throw new Error("Invalid operator audit search");
  const authenticated = path === "/api/operator/auth/audit" || path === "/api/operator/auth/me" || path === "/api/operator/auth/logout"
    || path === "/api/operator/auth/action" || path === "/api/operator/auth/action/options" || path === "/api/operator/auth/release" || path === "/api/operator/auth/payment" || path === "/api/operator/auth/payment/reconcile";
  const headers: Record<string, string> = { "Accept-Language": locale };
  if (expectedOperatorID !== undefined) {
    if (!authenticated || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(expectedOperatorID)) {
      throw new Error("Invalid operator context");
    }
    headers["X-Operator-Account-ID"] = expectedOperatorID;
  } else if (authenticated && method === "POST") throw new Error("Missing operator context");
  // Freeze both the displayed subject and intended target before the CSRF await.
  const payload = body === undefined ? undefined : JSON.stringify(body);
  const transport = { credentials: "same-origin", cache: "no-store", redirect: "error", ...(signal ? { signal } : {}) } as const;
  if (method === "POST") {
    const csrf = await fetch("/api/operator/auth/csrf", { ...transport, headers: { "Accept-Language": locale } });
    if (!csrf.ok) throw new ApiError(csrf.status, undefined);
    const data = await csrf.json() as { token?: unknown };
    if (typeof data.token !== "string" || !/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/.test(data.token)) throw new ApiError(503, undefined);
    headers["X-CSRF-Token"] = data.token;
    headers["Content-Type"] = "application/json";
  }
  signal?.throwIfAborted();
  const query = new URLSearchParams();
  if (auditSearch?.action) query.set("action", auditSearch.action);
  if (auditSearch?.subjectID) query.set("subjectID", auditSearch.subjectID);
  const response = await fetch(query.size ? `${path}?${query}` : path, { ...transport, method, headers, ...(payload === undefined ? {} : { body: payload }) });
  if (!response.ok) throw new ApiError(response.status, await response.json().catch(() => undefined));
  if (response.status === 204) return undefined as T;
  const text = await response.text();
  return (text ? JSON.parse(text) : undefined) as T;
}
