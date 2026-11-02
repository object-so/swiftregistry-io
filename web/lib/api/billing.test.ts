import { describe, expect, it } from "vitest";
import { isTestClientKey, usagePercent } from "./billing";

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
