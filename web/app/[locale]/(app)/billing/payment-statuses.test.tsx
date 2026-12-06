import { renderToStaticMarkup } from "react-dom/server";
import { beforeEach, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  redirect: (path: string) => { throw Object.assign(new Error(path), { digest: "NEXT_REDIRECT" }); },
  notFound: () => { throw Object.assign(new Error("not-found"), { digest: "NEXT_HTTP_ERROR_FALLBACK;404" }); },
}));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn(), authenticatedGet: vi.fn() }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn() }));

import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import BillingPage from "./page";
import CheckoutPage from "./checkout/page";
import SuccessPage from "./checkout/success/page";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };
const states = ["paid", "pending", "failed", "canceled", "partial_canceled"] as const;
const translations = [
  ["ko", ["결제 완료", "처리 중", "실패", "취소됨", "부분 취소"]],
  ["en", ["Paid", "Pending", "Failed", "Canceled", "Partially canceled"]],
  ["ja", ["支払い済み", "処理中", "失敗", "キャンセル済み", "一部キャンセル"]],
] as const;

beforeEach(() => {
  vi.clearAllMocks();
  vi.mocked(getSessionUser).mockResolvedValue({
    user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" }, memberships: [],
  });
  vi.mocked(getMyOrgs).mockResolvedValue([alpha, beta]);
});

it.each(translations.flatMap(([locale, labels]) => states.map((status, index) => ({ locale, status, label: labels[index] }))))(
  "P2-E-PAYMENT-STATUS $locale renders the selected organization's $status payment",
  async ({ locale, status, label }) => {
    vi.mocked(authenticatedGet).mockImplementation(async (path) => {
      if (path === "/api/orgs/" + beta.id + "/billing") return Response.json({
        tier: "free", status: "active", storageBytes: 0, transferBytes: 0,
        storageLimitBytes: 1_000_000_000, transferLimitBytes: 10_000_000_000, overageWon: 0,
      });
      if (path === "/api/orgs/" + beta.id + "/billing/payments") return Response.json([{
        periodStart: "2026-11-12T09:00:00Z", periodEnd: "2026-12-12T09:00:00Z", amountWon: 9900, status,
      }]);
      if (path === "/api/orgs/" + beta.id + "/billing/invoices?page=1&perPage=24") return Response.json({ items: [], page: 1, perPage: 24, hasMore: false });
      throw new Error("Unexpected organization request");
    });
    const holder = document.createElement("div");
    holder.innerHTML = renderToStaticMarkup(await BillingPage({
      params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: beta.id }),
    }));
    const cells = holder.querySelector("tbody tr")?.querySelectorAll("td");
    expect(cells).toHaveLength(3);
    expect(cells?.[2]?.textContent).toBe(label);
    expect(vi.mocked(authenticatedGet).mock.calls.map(([path]) => path)).toEqual([
      "/api/orgs/" + beta.id + "/billing", "/api/orgs/" + beta.id + "/billing/payments",
      "/api/orgs/" + beta.id + "/billing/invoices?page=1&perPage=24",
    ]);
  },
);

const invoice = {
  id: "00000000-0000-0000-0000-0000000000c1", organizationID: beta.id, environment: "test",
  period: "2026-10", revision: 1, periodStart: "2026-10-01T00:00:00Z", periodEnd: "2026-11-01T00:00:00Z",
  transferBytes: 103_000_000_000, includedBytes: 100_000_000_000, ratePerGBWon: 100,
  previousAmountWon: 0, amountWon: 300, collectedWon: 100, creditedWon: 0, balanceWon: 200,
  status: "open", reconciling: false, issuedAt: "2026-11-01T00:00:01Z",
};

it("shows issued, collected, credited and outstanding amounts independently with organization-bound pagination", async () => {
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith("/billing")) return Response.json({ tier: "free", status: "active", storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith("/payments")) return Response.json([]);
    if (path === `/api/orgs/${beta.id}/billing/invoices?page=2&perPage=24`) return Response.json({ items: [invoice], page: 2, perPage: 24, hasMore: true });
    throw new Error("Unexpected invoice request");
  });
  const holder = document.createElement("div");
  holder.innerHTML = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoicePage: "2" }) }));
  const section = holder.querySelector('[aria-labelledby="usage-invoices"]');
  expect(section?.textContent).toContain("2026-10");
  for (const amount of ["₩300", "₩100", "₩0", "₩200"]) expect(section?.textContent).toContain(amount);
  const links = Array.from(section?.querySelectorAll("nav a") ?? []).map(a => a.getAttribute("href"));
  expect(links).toEqual([`/en/billing?org=${beta.id}&invoicePage=1#usage-invoices`, `/en/billing?org=${beta.id}&invoicePage=3#usage-invoices`]);
});

it.each([403, 404])("discards the entire protected view when invoice access is revoked (%s)", async status => {
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith("/billing")) return Response.json({ tier: "pro", status: "active", storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith("/payments")) return Response.json([{ periodStart: invoice.periodStart, periodEnd: invoice.periodEnd, amountWon: 9900, status: "paid" }]);
    return new Response(null, { status });
  });
  const html = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id }) }));
  expect(html).toContain("Check your sign-in status");
  expect(html).not.toContain("9,900");
  expect(html).not.toContain("PRO");
  expect(html).not.toContain('id="usage-invoices"');
});

it("loads the exact owned invoice before offering card registration", async () => {
  vi.mocked(authenticatedGet).mockResolvedValueOnce(Response.json({ ...invoice, collectedWon: 0, balanceWon: 300 }));
  const html = renderToStaticMarkup(await CheckoutPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoice: invoice.id }) }));
  expect(html).toContain("₩300");
  expect(html).toContain("Confirm usage invoice payment");
  expect(html).not.toContain("9,900");
  expect(authenticatedGet).toHaveBeenCalledWith(`/api/orgs/${beta.id}/billing/invoices/${invoice.id}`);
});
it("does not turn an inaccessible invoice into subscription checkout", async () => {
  vi.mocked(authenticatedGet).mockResolvedValueOnce(new Response(null, { status: 404 }));
  await expect(CheckoutPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoice: invoice.id }) })).rejects.toThrow(`/en/billing?org=${beta.id}#usage-invoices`);
});
it("rejects duplicate invoice IDs before any invoice lookup", async () => {
  await expect(CheckoutPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoice: [invoice.id, invoice.id] }) })).rejects.toThrow(`/en/billing?org=${beta.id}`);
  expect(authenticatedGet).not.toHaveBeenCalled();
});
it("rejects duplicate invoice callback IDs before rendering authorization", async () => {
  await expect(SuccessPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoice: [invoice.id, invoice.id] }) })).rejects.toThrow("/en/billing");
  expect(authenticatedGet).not.toHaveBeenCalled();
});

it("accepts the same owned organization UUID in another case at checkout and provider return", async () => {
  vi.mocked(getSessionUser).mockResolvedValue({
    user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" },
    memberships: [{ organizationID: beta.id, name: beta.name, slug: beta.slug, role: "owner" }],
  });
  const query = { org: beta.id.toUpperCase() };
  const checkout = renderToStaticMarkup(await CheckoutPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve(query) }));
  expect(checkout).toContain("9,900");
  expect(authenticatedGet).toHaveBeenCalledExactlyOnceWith(`/api/orgs/${beta.id}/billing`);
  const callback = await SuccessPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve(query) });
  expect(callback.props.orgId).toBe(beta.id);
  expect(authenticatedGet).toHaveBeenCalledTimes(1);
});
it.each([undefined, [beta.id, beta.id], "00000000-0000-0000-0000-0000000000ff"])("never defaults an invalid or unowned billing org query (%j) to another membership", async org => {
  vi.mocked(getSessionUser).mockResolvedValue({
    user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" },
    memberships: [{ organizationID: beta.id, name: beta.name, slug: beta.slug, role: "owner" }],
  });
  await expect(CheckoutPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org }) })).rejects.toThrow("/en/billing");
  await expect(SuccessPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org }) })).rejects.toThrow("/en/billing");
  expect(authenticatedGet).not.toHaveBeenCalled();
});

it.each([['ko', '이용 종료일'], ['en', 'Service end date'], ['ja', '利用終了日']] as const)("labels a canceled subscription's paid access end rather than renewal in %s", async (locale, label) => {
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith("/billing")) return Response.json({ tier: "pro", status: "canceled", currentPeriodEnd: "2026-12-01T00:00:00Z", storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith("/payments")) return Response.json([]);
    return Response.json({ items: [], page: 1, perPage: 24, hasMore: false });
  });
  const html = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: beta.id }) }));
  expect(html).toContain(label);
  expect(html).not.toContain({ ko: "다음 결제일", en: "Next payment date", ja: "次回決済日" }[locale]);
});

it.each(["ko", "en", "ja"])("offers an organization-bound resume link for canceled paid access in %s", async locale => {
  const { getDictionary } = await import("@/lib/i18n");
  const t = getDictionary(locale).billing;
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith("/billing")) return Response.json({ tier: "pro", status: "canceled", currentPeriodEnd: "2026-12-01T00:00:00Z", storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith("/payments")) return Response.json([]);
    return Response.json({ items: [], page: 1, perPage: 24, hasMore: false });
  });
  const holder = document.createElement("div");
  holder.innerHTML = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: beta.id }) }));
  const link = Array.from(holder.querySelectorAll("a")).find(a => a.textContent === t.confirmResumeAction);
  expect(link).toHaveAttribute("href", `/${locale}/billing/checkout?org=${beta.id}`);
  expect(holder.textContent).not.toContain(t.upgradePro);
});
it("supports API page10000 and lets an empty page return to the previous page", async () => {
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith("/billing")) return Response.json({ tier: "free", status: "active", storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith("/payments")) return Response.json([]);
    if (path === `/api/orgs/${beta.id}/billing/invoices?page=10000&perPage=24`) return Response.json({ items: [], page: 10000, perPage: 24, hasMore: false });
    throw new Error("Unexpected invoice page");
  });
  const holder = document.createElement("div");
  holder.innerHTML = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale: "en" }), searchParams: Promise.resolve({ org: beta.id, invoicePage: "10000" }) }));
  expect(holder.textContent).toContain("No invoices on this page.");
  expect(holder.querySelector('nav[aria-label="Usage invoices"] a')).toHaveAttribute("href", `/en/billing?org=${beta.id}&invoicePage=9999#usage-invoices`);
});

const segmentLabels = [
  ['ko', '별도 확인 후 결제', '사용 기록 (UTC)'],
  ['en', 'Review and pay separately', 'Usage records (UTC)'],
  ['ja', '別途確認して決済', '使用記録（UTC）'],
] as const;
async function invoiceMarkup(locale: string, overrides: object = {}) {
  vi.mocked(authenticatedGet).mockImplementation(async path => {
    if (path.endsWith('/billing')) return Response.json({ tier: 'free', status: 'active', storageBytes: 0, transferBytes: 0, storageLimitBytes: null, transferLimitBytes: null, overageWon: 0 });
    if (path.endsWith('/payments')) return Response.json([]);
    return Response.json({ items: [{ ...invoice, collectedWon: 0, balanceWon: 300, settlementMode: 'confirmation_required', firstUsageAt: '2026-10-01T00:00:00Z', lastUsageAt: '2026-10-20T12:00:00Z', usageTransferBytes: 100_000_000_001, ...overrides }], page: 1, perPage: 24, hasMore: false });
  });
  const holder = document.createElement('div');
  holder.innerHTML = renderToStaticMarkup(await BillingPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: beta.id }) }));
  return holder.querySelector('[aria-labelledby="usage-invoices"]')!;
}
it.each(segmentLabels)('displays actual usage records and manual settlement in %s', async (locale, mode, range) => {
  const section = await invoiceMarkup(locale);
  expect(section.textContent).toContain(mode);
  expect(section.textContent).toContain(range);
  expect(section.querySelectorAll('time')).toHaveLength(2);
  expect(section.textContent).toContain('2026-10-01 00:00');
  expect(section.textContent).toContain('2026-10-20 12:00');
  expect(section.textContent).toContain('100.000000001 GB');
});
it('describes automatic eligibility without claiming an open invoice is already settled', async () => {
  const section = await invoiceMarkup('en', { settlementMode: 'automatic' });
  expect(section.textContent).toContain('Automatic settlement with the registered method');
  expect(section.textContent).not.toContain('The usage invoice is settled.');
});
it('keeps an unresolved invoice in checking state and does not offer another charge', async () => {
  const section = await invoiceMarkup('en', { settlementMode: 'processing', reconciling: true });
  expect(section.textContent).toContain('Checking settlement result');
  expect(section.querySelector('a[href*="/checkout"]')).toBeNull();
});
it('does not render an invented time range when source timestamps are invalid or reversed', async () => {
  const section = await invoiceMarkup('en', { firstUsageAt: 'invalid', lastUsageAt: '2026-10-01T00:00:00Z' });
  expect(section.querySelectorAll('time')).toHaveLength(0);
  expect(section.textContent).not.toContain('Invalid Date');
});
