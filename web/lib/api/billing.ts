import { ApiError, resolveManagementBaseUrl } from "./client";
import type { components } from "./management";

export interface BillingSnapshot {
  tier: "free" | "pro" | "enterprise";
  status: "active" | "past_due" | "canceled";
  currentPeriodStart?: string | null;
  currentPeriodEnd?: string | null;
  storageBytes: number;
  transferBytes: number;
  storageLimitBytes: number | null;
  transferLimitBytes: number | null;
  /** Current UTC month estimate from billable Pro usage, retained after entitlement expiry. */
  overageWon: number;
  actualTransferBillingSince?: string;
}

export function actualTransferBillingDate(value: string | undefined, locale: string): string | undefined {
  if (typeof value !== "string") return undefined;
  const time = Date.parse(value);
  if (!Number.isFinite(time)) return undefined;
  return new Intl.DateTimeFormat(locale, { dateStyle: "medium", timeStyle: "short", timeZone: "UTC" }).format(time) + " UTC";
}

export function usagePercent(bytes: number, limit: number | null): number | null {
  return limit == null || limit <= 0 ? null : Math.round(bytes / limit * 100);
}

export function isTestClientKey(key: string | undefined): key is string {
  return typeof key === "string" && /^test_ck_[A-Za-z0-9_-]+$/.test(key);
}

/** Same credential, locale, and signed-CSRF boundary as createManagementClient. */
export async function billingPost<T>(orgId: string, action: "customer-key" | "prepare" | "confirm" | "cancel", locale: string, body: object = {}): Promise<T> {
  return billingWrite<T>(orgId, action, locale, body);
}

async function billingWrite<T>(orgId: string, action: string, locale: string, body: object): Promise<T> {
  const base = resolveManagementBaseUrl();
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

export type BillingInvoice = components["schemas"]["BillingInvoice"];
export type BillingInvoicePage = components["schemas"]["BillingInvoicePage"];

export type BillingPayment = components["schemas"]["BillingPayment"];
export type BillingConfirmation = components["schemas"]["BillingConfirmation"];
export type BillingConfirmationProgress = components["schemas"]["BillingConfirmationProgress"];

export async function getBillingConfirmation(orgId: string, id: string, locale: string): Promise<BillingConfirmation | BillingConfirmationProgress | BillingSnapshot | BillingInvoice> {
  const base = resolveManagementBaseUrl();
  const response = await fetch(`${base}/api/orgs/${encodeURIComponent(orgId)}/billing/confirmations/${encodeURIComponent(id)}`, {
    credentials: "include", cache: "no-store", headers: { "Accept-Language": locale },
  });
  if (!response.ok) throw new ApiError(response.status, undefined);
  return response.json();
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


/** Uses the same server-side authenticated GET as the billing snapshot. */
export async function getBillingInvoices(
  orgId: string,
  get: (path: string) => Promise<Response | null>,
  page = 1,
  perPage = 24,
): Promise<BillingInvoicePage> {
  const query = new URLSearchParams({ page: String(page), perPage: String(perPage) });
  const response = await get(`/api/orgs/${encodeURIComponent(orgId)}/billing/invoices?${query}`);
  if (!response) throw new ApiError(401, undefined);
  if (!response.ok) throw new ApiError(response.status, undefined);
  return response.json() as Promise<BillingInvoicePage>;
}

export async function getBillingInvoice(
  orgId: string,
  invoiceId: string,
  get: (path: string) => Promise<Response | null>,
): Promise<BillingInvoice> {
  const response = await get(`/api/orgs/${encodeURIComponent(orgId)}/billing/invoices/${encodeURIComponent(invoiceId)}`);
  if (!response) throw new ApiError(401, undefined);
  if (!response.ok) throw new ApiError(response.status, undefined);
  return response.json() as Promise<BillingInvoice>;
}


/** Registration only; the returned quote still needs an explicit confirmation. */
export async function prepareBillingInvoice(
  orgId: string,
  invoiceId: string,
  locale: string,
  body: { authKey: string; customerKey: string },
): Promise<BillingConfirmation> {
  return billingWrite(orgId, `invoices/${encodeURIComponent(invoiceId)}/prepare`, locale, body);
}

export async function confirmBillingInvoice(orgId: string, confirmationID: string, locale: string): Promise<BillingInvoice | BillingConfirmationProgress> {
  return billingPost(orgId, "confirm", locale, { confirmationID });
}
