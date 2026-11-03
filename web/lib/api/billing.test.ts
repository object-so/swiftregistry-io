import { describe, expect, it, vi } from "vitest";
import { getBillingPayments, isTestClientKey, usagePercent } from "./billing";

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
