import { StrictMode } from "react";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { billingPost, getBillingConfirmation, prepareBillingInvoice, type BillingConfirmation, type BillingInvoice } from "@/lib/api/billing";
import { ApiError } from "@/lib/api/client";
import { getDictionary, locales } from "@/lib/i18n";
import { BillingAuthorization } from "./BillingCheckout";

vi.mock("@/lib/api/billing", async importOriginal => ({
  ...await importOriginal<typeof import("@/lib/api/billing")>(), billingPost: vi.fn(), getBillingConfirmation: vi.fn(), prepareBillingInvoice: vi.fn(),
}));

const post = vi.mocked(billingPost);
const lookup = vi.mocked(getBillingConfirmation);
const org = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const other = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const quote: BillingConfirmation = {
  confirmationID: "cccccccc-cccc-4ccc-8ccc-cccccccccccc", organizationID: org,
  organizationName: "mycompany", tier: "pro", purpose: "start", amountWon: 9900,
  currentPeriodStart: "2026-11-13T09:00:00Z", currentPeriodEnd: "2026-12-13T09:00:00Z",
  paymentMethod: "CARD •••• 1234", expiresAt: new Date(Date.now() + 300_000).toISOString(),
};
const titles = { ko: "Pro 구독 시작 확인", en: "Confirm Pro subscription", ja: "Pro 購読開始の確認" };
const buttons = { ko: "구독 시작", en: "Start subscription", ja: "購読開始" };

afterEach(() => { window.history.replaceState(null, "", "/"); });

beforeEach(() => {
  post.mockReset();
  vi.mocked(prepareBillingInvoice).mockReset();
  lookup.mockReset();
  window.history.replaceState(null, "", `/ko/billing/checkout/success?org=${org}&authKey=synthetic-auth&customerKey=synthetic-customer`);
});

const active = { tier: "pro", status: "active", storageBytes: 0, transferBytes: 0, overageWon: 0 } as const;
it("preserves the provider's masked suffix without inventing the hidden digit", async () => {
  post.mockResolvedValueOnce({ ...quote, paymentMethod: "CARD •••• 123*" });
  render(<BillingAuthorization locale="ko" orgId={org} />);
  await screen.findByRole("heading", { name: titles.ko });
  expect(screen.getByText("카드 •••• 123*")).toBeVisible();
  expect(screen.queryByText("카드 •••• 1234")).not.toBeInTheDocument();
  expect(post).toHaveBeenCalledTimes(1);
});
function lookupURL() {
  window.history.replaceState(null, "", `/ko/billing/checkout/success?org=${org}&confirmation=${quote.confirmationID}`);
}

it("restores a quote through read-only lookup and waits for explicit approval", async () => {
  lookupURL(); lookup.mockResolvedValueOnce(quote); post.mockResolvedValueOnce(active);
  render(<StrictMode><BillingAuthorization locale="ko" orgId={org} /></StrictMode>);
  await screen.findByRole("heading", { name: titles.ko });
  expect(lookup).toHaveBeenCalledTimes(1);
  expect(lookup).toHaveBeenCalledWith(org, quote.confirmationID, "ko");
  expect(post).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: buttons.ko }));
  await screen.findByText(getDictionary("ko").billing.authorized);
  expect(post).toHaveBeenCalledTimes(1);
  expect(post).toHaveBeenCalledWith(org, "confirm", "ko", { confirmationID: quote.confirmationID });
});

it("never repeats a payment when lookup reports processing", async () => {
  lookupURL(); lookup.mockResolvedValueOnce({ confirmationID: quote.confirmationID, state: "processing" });
  render(<BillingAuthorization locale="ko" orgId={org} />);
  await screen.findByText(getDictionary("ko").billing.confirmationUnknown);
  expect(post).not.toHaveBeenCalled();
  expect(lookup).toHaveBeenCalledTimes(1);
  expect(screen.queryByRole("button", { name: buttons.ko })).not.toBeInTheDocument();
});

it("uses payment history instead of retrying an ambiguous confirmation", async () => {
  post.mockResolvedValueOnce(quote).mockRejectedValueOnce(new Error("synthetic response loss"));
  render(<BillingAuthorization locale="ko" orgId={org} />);
  fireEvent.click(await screen.findByRole("button", { name: buttons.ko }));
  await screen.findByText(getDictionary("ko").billing.confirmationUnknown);
  expect(screen.queryByRole("button", { name: buttons.ko })).not.toBeInTheDocument();
  expect(screen.getByRole("link", { name: getDictionary("ko").billing.checkPaymentHistory })).toHaveAttribute("href", `/ko/billing?org=${org}`);
  expect(post).toHaveBeenCalledTimes(2);
});

it("clears private confirmation details when current billing access is lost", async () => {
  post.mockResolvedValueOnce(quote).mockRejectedValueOnce(new ApiError(404, undefined));
  render(<BillingAuthorization locale="ko" orgId={org} />);
  fireEvent.click(await screen.findByRole("button", { name: buttons.ko }));
  expect(await screen.findByRole("alert")).toHaveTextContent(getDictionary("ko").billing.verifyBillingAccess);
  expect(screen.queryByText("mycompany")).not.toBeInTheDocument();
  expect(screen.queryByText(/1234/)).not.toBeInTheDocument();
  expect(post).toHaveBeenCalledTimes(2);
});

it("sends one confirmation for two clicks before the response arrives", async () => {
  let finish!: (value: typeof active) => void;
  post.mockResolvedValueOnce(quote).mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<BillingAuthorization locale="ko" orgId={org} />);
  const button = await screen.findByRole("button", { name: buttons.ko });
  act(() => { fireEvent.click(button); fireEvent.click(button); });
  expect(post.mock.calls.filter(([, action]) => action === "confirm")).toHaveLength(1);
  await act(async () => { finish(active); });
  await screen.findByText(getDictionary("ko").billing.authorized);
});

it("shows zero base charge and unchanged service period when resuming", async () => {
  post.mockResolvedValueOnce({ ...quote, purpose: "resume", amountWon: 0 }).mockResolvedValueOnce(active);
  render(<BillingAuthorization locale="ko" orgId={org} />);
  await screen.findByRole("heading", { name: getDictionary("ko").billing.confirmResumeTitle });
  expect(screen.getByText("₩0")).toBeVisible();
  expect(screen.getByText(/2026-12-13/)).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: getDictionary("ko").billing.confirmResumeAction }));
  await screen.findByText(getDictionary("ko").billing.resumed);
  expect(screen.queryByText(getDictionary("ko").billing.authorized)).not.toBeInTheDocument();
});

it.each(locales)("requires explicit confirmation of the server quote in %s", async locale => {
  post.mockResolvedValueOnce(quote).mockResolvedValueOnce({
    tier: "pro", status: "active", storageBytes: 0, transferBytes: 0, overageWon: 0,
  });
  render(<StrictMode><BillingAuthorization locale={locale} orgId={org} /></StrictMode>);
  await screen.findByRole("heading", { name: titles[locale] });
  expect(screen.getByText("mycompany")).toBeVisible();
  expect(screen.getByText(/9,900/)).toBeVisible();
  expect(screen.getByText(/1234/)).toBeVisible();
  expect(screen.getByText(/2026-12-13/)).toBeVisible();
  expect(screen.queryByText(getDictionary(locale).billing.authorized)).not.toBeInTheDocument();
  expect(post).toHaveBeenCalledTimes(1);
  expect(post).toHaveBeenCalledWith(org, "prepare", locale, { authKey: "synthetic-auth", customerKey: "synthetic-customer" });
  expect(window.location.search).not.toMatch(/authKey|customerKey/);
  fireEvent.click(screen.getByRole("button", { name: buttons[locale] }));
  await screen.findByText(getDictionary(locale).billing.authorized);
  expect(post).toHaveBeenLastCalledWith(org, "confirm", locale, { confirmationID: quote.confirmationID });
  expect(post.mock.calls.filter(([, action]) => action === "confirm")).toHaveLength(1);
});

it("does not display or approve a quote for another organization", async () => {
  post.mockResolvedValueOnce({ ...quote, organizationID: other, organizationName: "Other private organization" });
  render(<BillingAuthorization locale="ko" orgId={org} />);
  await screen.findByRole("alert");
  expect(screen.queryByText("Other private organization")).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: buttons.ko })).not.toBeInTheDocument();
  expect(post).toHaveBeenCalledTimes(1);
});

it("ignores a late registration result after the selected organization changes", async () => {
  let complete!: (value: BillingConfirmation) => void;
  post.mockReturnValueOnce(new Promise(resolve => { complete = resolve; }));
  const view = render(<BillingAuthorization locale="ko" orgId={org} />);
  await waitFor(() => expect(post).toHaveBeenCalledTimes(1));
  view.rerender(<BillingAuthorization locale="ko" orgId={other} />);
  await act(async () => { complete(quote); });
  expect(screen.queryByText(getDictionary("ko").billing.authorized)).not.toBeInTheDocument();
  expect(screen.queryByText("mycompany")).not.toBeInTheDocument();
  expect(post.mock.calls.filter(([, action]) => action === "confirm")).toHaveLength(0);
});

it("P2-D-BILLING strips provider credentials but retains the verified organization before authorization", () => {
  window.history.replaceState(null, "", "/en/billing/checkout/success?org=foreign&authKey=fixture_auth&customerKey=fixture_customer#discard");
  render(<BillingAuthorization locale="en" orgId={org} />);
  expect(window.location.search).toBe(`?org=${org}`);
  expect(window.location.hash).toBe("");
  expect(post).not.toHaveBeenCalled();
  expect(lookup).not.toHaveBeenCalled();
});

it("P2-D-BILLING missing credentials keep organization context without sending a request", () => {
  window.history.replaceState(null, "", `/en/billing/checkout/success?org=${org}&authKey=fixture_auth`);
  render(<BillingAuthorization locale="en" orgId={org} />);
  expect(screen.getByRole("alert")).toHaveTextContent(getDictionary("en").billing.failed);
  expect(post).not.toHaveBeenCalled();
  expect(lookup).not.toHaveBeenCalled();
  expect(window.location.search).toBe(`?org=${org}`);
});

it("P2-D-BILLING completion returns to the authorized organization's billing page", async () => {
  window.history.replaceState(null, "", `/en/billing/checkout/success?org=${org}&authKey=fixture_auth&customerKey=fixture_customer`);
  post.mockResolvedValueOnce(quote).mockResolvedValueOnce(active);
  render(<BillingAuthorization locale="en" orgId={org} />);
  fireEvent.click(await screen.findByRole("button", { name: buttons.en }));
  await screen.findByText(getDictionary("en").billing.authorized);
  expect(screen.getByRole("link", { name: getDictionary("en").billing.checkPaymentHistory })).toHaveAttribute("href", `/en/billing?org=${org}`);
  expect(post).toHaveBeenLastCalledWith(org, "confirm", "en", { confirmationID: quote.confirmationID });
});

const invoiceID = "dddddddd-dddd-4ddd-8ddd-dddddddddddd";
const usageQuote: BillingConfirmation = {
  ...quote, purpose: "usage", invoiceID, invoiceRevision: 2, amountWon: 300,
  currentPeriodStart: "2026-10-01T00:00:00Z", currentPeriodEnd: "2026-11-01T00:00:00Z",
  firstUsageAt: "2026-10-10T00:00:00Z", lastUsageAt: "2026-10-20T00:00:00Z", usageTransferBytes: 3_000_000_000,
};
const paidInvoice: BillingInvoice = {
  id: invoiceID, organizationID: org, environment: "test", period: "2026-10", revision: 2,
  periodStart: "2026-10-01T00:00:00Z", periodEnd: "2026-11-01T00:00:00Z", transferBytes: 103_000_000_000,
  includedBytes: 100_000_000_000, ratePerGBWon: 100, previousAmountWon: 0, amountWon: 300,
  collectedWon: 300, creditedWon: 0, balanceWon: 0, status: "paid", reconciling: false, issuedAt: "2026-11-01T00:00:01Z",
  settlementMode: "settled",
};
function invoiceURL(confirmation = false) {
  window.history.replaceState(null, "", `/ko/billing/checkout/success?org=${org}&invoice=${invoiceID}&${confirmation ? `confirmation=${quote.confirmationID}` : "authKey=synthetic-auth&customerKey=synthetic-customer"}`);
}
it.each(locales)("settles only the bound usage invoice after explicit approval in %s", async locale => {
  invoiceURL(); vi.mocked(prepareBillingInvoice).mockResolvedValueOnce(usageQuote); post.mockResolvedValueOnce(paidInvoice);
  render(<StrictMode><BillingAuthorization locale={locale} orgId={org} invoiceId={invoiceID} /></StrictMode>);
  const t = getDictionary(locale).billing;
  await screen.findByRole("heading", { name: t.confirmInvoiceTitle });
  expect(screen.getByText({ ko: "결제 대상", en: "Payment for", ja: "決済対象" }[locale])).toBeVisible();
  expect(screen.getByText(`2026-10 · ${t.invoiceRevision} 2`)).toBeVisible();
  expect(screen.getByText(/2026-10-10/)).toBeVisible();
  expect(prepareBillingInvoice).toHaveBeenCalledTimes(1);
  expect(prepareBillingInvoice).toHaveBeenCalledWith(org, invoiceID, locale, { authKey: "synthetic-auth", customerKey: "synthetic-customer" });
  expect(post).not.toHaveBeenCalled();
  expect(window.location.search).not.toMatch(/authKey|customerKey/);
  expect(new URLSearchParams(window.location.search).get("invoice")).toBe(invoiceID);
  fireEvent.click(screen.getByRole("button", { name: t.confirmInvoiceAction }));
  await screen.findByText(t.invoiceSettled);
  expect(post).toHaveBeenCalledTimes(1);
  expect(post).toHaveBeenCalledWith(org, "confirm", locale, { confirmationID: quote.confirmationID });
  expect(screen.queryByText(t.authorized)).not.toBeInTheDocument();
});
it("never falls back to subscription preparation for an unbound invoice callback", async () => {
  invoiceURL(); render(<BillingAuthorization locale="en" orgId={org} />);
  await screen.findByRole("alert");
  expect(post).not.toHaveBeenCalled(); expect(prepareBillingInvoice).not.toHaveBeenCalled(); expect(lookup).not.toHaveBeenCalled();
});
it("rejects a subscription quote returned for invoice preparation", async () => {
  invoiceURL(); vi.mocked(prepareBillingInvoice).mockResolvedValueOnce(quote);
  render(<BillingAuthorization locale="en" orgId={org} invoiceId={invoiceID} />);
  await screen.findByRole("alert");
  expect(screen.queryByText("mycompany")).not.toBeInTheDocument(); expect(post).not.toHaveBeenCalled();
});
it("does not retry an ambiguous usage charge", async () => {
  invoiceURL(); vi.mocked(prepareBillingInvoice).mockResolvedValueOnce(usageQuote); post.mockRejectedValueOnce(new Error("response lost"));
  render(<BillingAuthorization locale="en" orgId={org} invoiceId={invoiceID} />);
  fireEvent.click(await screen.findByRole("button", { name: getDictionary("en").billing.confirmInvoiceAction }));
  await screen.findByText(getDictionary("en").billing.confirmationUnknown);
  expect(post).toHaveBeenCalledTimes(1);
  expect(screen.queryByRole("button", { name: getDictionary("en").billing.confirmInvoiceAction })).not.toBeInTheDocument();
});
it("restores a settled invoice through read-only confirmation lookup", async () => {
  invoiceURL(true); lookup.mockResolvedValueOnce(paidInvoice);
  render(<BillingAuthorization locale="en" orgId={org} invoiceId={invoiceID} />);
  await screen.findByText(getDictionary("en").billing.invoiceSettled);
  expect(post).not.toHaveBeenCalled(); expect(prepareBillingInvoice).not.toHaveBeenCalled();
});
it("discards a late quote after switching to another invoice in the same organization", async () => {
  let finish!: (value: BillingConfirmation) => void;
  invoiceURL(); vi.mocked(prepareBillingInvoice).mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  const view = render(<BillingAuthorization locale="en" orgId={org} invoiceId={invoiceID} />);
  await waitFor(() => expect(prepareBillingInvoice).toHaveBeenCalledTimes(1));
  view.rerender(<BillingAuthorization locale="en" orgId={org} invoiceId="eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee" />);
  await act(async () => { finish(usageQuote); });
  expect(screen.queryByText("mycompany")).not.toBeInTheDocument(); expect(post).not.toHaveBeenCalled();
});

it("rejects an invoice review without a valid server-issued revision", async () => {
  invoiceURL(); vi.mocked(prepareBillingInvoice).mockResolvedValueOnce({ ...usageQuote, invoiceRevision: 0 });
  render(<BillingAuthorization locale="en" orgId={org} invoiceId={invoiceID} />);
  await screen.findByRole("alert");
  expect(post).not.toHaveBeenCalled();
  expect(screen.queryByText("mycompany")).not.toBeInTheDocument();
});
