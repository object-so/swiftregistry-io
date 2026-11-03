import { ApiError, resolveBaseUrl } from "./client";

export interface BillingSnapshot {
  tier: "free" | "pro" | "enterprise";
  status: "active" | "past_due" | "canceled";
  currentPeriodStart?: string | null;
  currentPeriodEnd?: string | null;
  storageBytes: number;
  transferBytes: number;
  storageLimitBytes: number | null;
  transferLimitBytes: number | null;
  overageWon: number;
}

export function usagePercent(bytes: number, limit: number | null): number | null {
  return limit == null || limit <= 0 ? null : Math.round(bytes / limit * 100);
}

export function isTestClientKey(key: string | undefined): key is string {
  return typeof key === "string" && /^test_ck_[A-Za-z0-9_-]+$/.test(key);
}

/** Same credential, locale, and signed-CSRF boundary as createManagementClient. */
export async function billingPost<T>(orgId: string, action: "customer-key" | "authorize" | "cancel", locale: string, body: object = {}): Promise<T> {
  const base = resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
  const csrf = await fetch(`${base}/api/auth/csrf`, { credentials: "include", cache: "no-store", headers: { "Accept-Language": locale } });
  if (!csrf.ok) throw new ApiError(csrf.status, undefined);
  const { token } = await csrf.json() as { token?: unknown };
  if (typeof token !== "string" || !/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/.test(token)) throw new ApiError(503, undefined);
  const response = await fetch(`${base}/api/orgs/${encodeURIComponent(orgId)}/billing/${action}`, {
    method: "POST", credentials: "include", cache: "no-store",
    headers: { "Content-Type": "application/json", "X-CSRF-Token": token, "Accept-Language": locale },
    body: JSON.stringify(body),
  });
  if (!response.ok) throw new ApiError(response.status, undefined);
  return response.json() as Promise<T>;
}

export interface BillingPayment {
  periodStart: string;
  periodEnd: string;
  amountWon: number;
  status: "paid" | "pending";
}

/** Inject the snapshot's authenticated GET so server cookies stay on the server. */
export async function getBillingPayments(
  orgId: string,
  get: (path: string) => Promise<Response | null>,
): Promise<BillingPayment[]> {
  const response = await get(`/api/orgs/${encodeURIComponent(orgId)}/billing/payments`);
  if (!response) throw new ApiError(401, undefined);
  if (!response.ok) throw new ApiError(response.status, undefined);
  return response.json() as Promise<BillingPayment[]>;
}
