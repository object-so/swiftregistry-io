import { afterEach, describe, expect, it, vi } from "vitest";
import { confirmBillingInvoice, prepareBillingInvoice, getBillingConfirmation, getBillingInvoice, getBillingInvoices, getBillingPayments, isTestClientKey, usagePercent } from "./billing";

afterEach(() => vi.restoreAllMocks());

describe("billing display and test-key boundary", () => {
  it("shows real percentages including excess and unlimited contracts", () => {
    expect(usagePercent(2_500_000_000, 10_000_000_000)).toBe(25);
    expect(usagePercent(101_000_000_000, 100_000_000_000)).toBe(101);
    expect(usagePercent(0, null)).toBeNull();
  });
  it("accepts only test client keys", () => {
    expect(isTestClientKey("test_ck_synthetic")).toBe(true);
    expect(isTestClientKey("live_ck_synthetic")).toBe(false);
    expect(isTestClientKey(undefined)).toBe(false);
    expect(isTestClientKey("test_sk_synthetic")).toBe(false);
  });
});

describe("read-only billing confirmation lookup", () => {
  it("encodes both identities and uses authenticated no-store GET without a body", async () => {
    const result = { confirmationID: "confirmation/id", state: "processing" };
    const fetcher = vi.spyOn(globalThis, "fetch").mockResolvedValue(Response.json(result));
    await expect(getBillingConfirmation("org/id", "confirmation/id", "ja")).resolves.toEqual(result);
    expect(fetcher).toHaveBeenCalledTimes(1);
    expect(fetcher).toHaveBeenCalledWith(expect.stringMatching(/\/api\/orgs\/org%2Fid\/billing\/confirmations\/confirmation%2Fid$/), {
      credentials: "include", cache: "no-store", headers: { "Accept-Language": "ja" },
    });
    expect(fetcher.mock.calls[0][1]?.method ?? "GET").toBe("GET");
    expect(fetcher.mock.calls[0][1]?.body).toBeUndefined();
  });
  it("returns processing without making a second request", async () => {
    const result = { confirmationID: "confirmation", state: "processing" };
    const fetcher = vi.spyOn(globalThis, "fetch").mockResolvedValue(Response.json(result, { status: 202 }));
    await expect(getBillingConfirmation("org", "confirmation", "en")).resolves.toEqual(result);
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
  it.each([401, 404, 409, 503])("preserves lookup failure %s without retrying or charging", async status => {
    const fetcher = vi.spyOn(globalThis, "fetch").mockResolvedValue(new Response(null, { status }));
    await expect(getBillingConfirmation("org", "confirmation", "ko")).rejects.toMatchObject({ status });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
});

describe("getBillingPayments", () => {
  it("fetches and parses the normal list with the authenticated helper", async () => {
    const rows = [{ periodStart: "2026-11-01T00:00:00Z", periodEnd: "2026-12-01T00:00:00Z", amountWon: 9900, status: "paid" }];
    const get = vi.fn().mockResolvedValue(Response.json(rows));
    await expect(getBillingPayments("org/id", get)).resolves.toEqual(rows);
    expect(get).toHaveBeenCalledWith("/api/orgs/org%2Fid/billing/payments");
  });
  it("returns an empty list", async () => {
    await expect(getBillingPayments("org", async () => Response.json([]))).resolves.toEqual([]);
  });
  it("rejects a non-ok response", async () => {
    await expect(getBillingPayments("org", async () => new Response(null, { status: 500 }))).rejects.toMatchObject({ status: 500 });
  });
  it("preserves 503 for the disabled billing state", async () => {
    await expect(getBillingPayments("org", async () => new Response(null, { status: 503 }))).rejects.toMatchObject({ status: 503 });
  });
  it("preserves an expired or missing session", async () => {
    for (const response of [null, new Response(null, { status: 401 })]) {
      await expect(getBillingPayments("org", async () => response)).rejects.toMatchObject({ status: 401 });
    }
  });
});


describe("read-only usage invoice contracts", () => {
  const invoice = {
    id: "00000000-0000-0000-0000-000000000001", organizationID: "00000000-0000-0000-0000-000000000002",
    environment: "test", period: "2026-10", revision: 1,
    periodStart: "2026-10-01T00:00:00Z", periodEnd: "2026-11-01T00:00:00Z",
    transferBytes: 101_000_000_000, includedBytes: 100_000_000_000, ratePerGBWon: 100,
    previousAmountWon: 0, amountWon: 100, collectedWon: 0, creditedWon: 0, balanceWon: 100,
    status: "processing", reconciling: true, issuedAt: "2026-11-01T00:00:00Z",
  };
  it("encodes the organization and preserves page and processing metadata", async () => {
    const page = { items: [invoice], page: 2, perPage: 1, hasMore: true };
    const get = vi.fn().mockResolvedValue(Response.json(page));
    await expect(getBillingInvoices("org/id", get, 2, 1)).resolves.toEqual(page);
    expect(get).toHaveBeenCalledTimes(1);
    expect(get).toHaveBeenCalledWith("/api/orgs/org%2Fid/billing/invoices?page=2&perPage=1");
  });
  it("encodes both direct URL identities without posting a payment", async () => {
    const get = vi.fn().mockResolvedValue(Response.json(invoice));
    await expect(getBillingInvoice("org/id", "invoice/id", get)).resolves.toEqual(invoice);
    expect(get).toHaveBeenCalledTimes(1);
    expect(get).toHaveBeenCalledWith("/api/orgs/org%2Fid/billing/invoices/invoice%2Fid");
  });
  it("preserves missing session, denied identity and disabled service errors", async () => {
    for (const status of [null, 401, 404, 503]) {
      const get = async () => status == null ? null : new Response(null, { status });
      await expect(getBillingInvoices("org", get)).rejects.toMatchObject({ status: status ?? 401 });
      await expect(getBillingInvoice("org", "invoice", get)).rejects.toMatchObject({ status: status ?? 401 });
    }
  });
  it("preserves the empty last-page result", async () => {
    const page = { items: [], page: 1, perPage: 24, hasMore: false };
    await expect(getBillingInvoices("org", async () => Response.json(page))).resolves.toEqual(page);
  });
});


describe("manual invoice authorization boundary", () => {
  const token = "a".repeat(32) + "." + "b".repeat(64);
  it("registers through the invoice-only route with CSRF and no confirmation request", async () => {
    const quote = { confirmationID: "quote", invoiceID: "invoice/id", purpose: "usage", amountWon: 100 };
    const fetcher = vi.spyOn(globalThis, "fetch")
      .mockResolvedValueOnce(Response.json({ token }))
      .mockResolvedValueOnce(Response.json(quote));
    await expect(prepareBillingInvoice("org/id", "invoice/id", "ja", { authKey: "synthetic-auth", customerKey: "synthetic-customer" })).resolves.toEqual(quote);
    expect(fetcher).toHaveBeenCalledTimes(2);
    expect(fetcher.mock.calls[1][0]).toEqual(expect.stringMatching(/\/api\/orgs\/org%2Fid\/billing\/invoices\/invoice%2Fid\/prepare$/));
    expect(fetcher.mock.calls[1][1]).toMatchObject({ method: "POST", credentials: "include", cache: "no-store", headers: { "X-CSRF-Token": token, "Accept-Language": "ja" } });
    expect(JSON.parse(String(fetcher.mock.calls[1][1]?.body))).toEqual({ authKey: "synthetic-auth", customerKey: "synthetic-customer" });
  });
  it("sends only the confirmation identity after explicit consent", async () => {
    const result = { id: "invoice", status: "paid", amountWon: 100, collectedWon: 100, creditedWon: 0, balanceWon: 0 };
    const fetcher = vi.spyOn(globalThis, "fetch")
      .mockResolvedValueOnce(Response.json({ token }))
      .mockResolvedValueOnce(Response.json(result));
    await expect(confirmBillingInvoice("org", "quote", "ko")).resolves.toEqual(result);
    expect(fetcher).toHaveBeenCalledTimes(2);
    expect(fetcher.mock.calls[1][0]).toEqual(expect.stringMatching(/\/billing\/confirm$/));
    expect(JSON.parse(String(fetcher.mock.calls[1][1]?.body))).toEqual({ confirmationID: "quote" });
  });
  it("never posts with an invalid CSRF token", async () => {
    const fetcher = vi.spyOn(globalThis, "fetch").mockResolvedValue(Response.json({ token: "invalid" }));
    await expect(prepareBillingInvoice("org", "invoice", "en", { authKey: "synthetic", customerKey: "synthetic" })).rejects.toMatchObject({ status: 503 });
    expect(fetcher).toHaveBeenCalledTimes(1);
  });
  it("preserves an uncertain payment result without automatic retry", async () => {
    const fetcher = vi.spyOn(globalThis, "fetch")
      .mockResolvedValueOnce(Response.json({ token }))
      .mockResolvedValueOnce(new Response(null, { status: 502 }));
    await expect(confirmBillingInvoice("org", "quote", "en")).rejects.toMatchObject({ status: 502 });
    expect(fetcher).toHaveBeenCalledTimes(2);
  });
});
