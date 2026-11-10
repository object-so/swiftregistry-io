import { act, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { BillingAuthorization } from "./BillingCheckout";
import { getDictionary } from "@/lib/i18n";
const api = vi.hoisted(() => ({ post: vi.fn() }));
vi.mock("@/lib/api/billing", () => ({ billingPost: api.post, isTestClientKey: () => false }));
const org = "00000000-0000-0000-0000-0000000000a1";
const t = getDictionary("en").billing;
beforeEach(() => { vi.resetAllMocks(); api.post.mockResolvedValue({}); });
afterEach(() => { history.replaceState(null, "", "/"); });
it("P2-D-BILLING strips provider credentials but retains the verified organization before authorization", () => {
  history.replaceState(null, "", "/en/billing/checkout/success?org=foreign&authKey=fixture_auth&customerKey=fixture_customer#discard");
  render(<BillingAuthorization locale="en" orgId={org} />);
  expect(window.location.search).toBe(`?org=${org}`);
  expect(window.location.hash).toBe("");
  expect(api.post).toHaveBeenCalledExactlyOnceWith(org, "authorize", "en", { authKey: "fixture_auth", customerKey: "fixture_customer" });
});
it("P2-D-BILLING missing credentials keep organization context without sending a request", async () => {
  history.replaceState(null, "", `/en/billing/checkout/success?org=${org}&authKey=fixture_auth`);
  render(<BillingAuthorization locale="en" orgId={org} />);
  expect(screen.getByRole("status")).toHaveTextContent(t.failed);
  expect(api.post).not.toHaveBeenCalled();
  expect(window.location.search).toBe(`?org=${org}`);
});
it("P2-D-BILLING completion returns to the authorized organization's billing page", async () => {
  history.replaceState(null, "", `/en/billing/checkout/success?org=${org}&authKey=fixture_auth&customerKey=fixture_customer`);
  await act(async () => { render(<BillingAuthorization locale="en" orgId={org} />); });
  expect(screen.getByRole("status")).toHaveTextContent(t.authorized);
  expect(screen.getByRole("link", { name: t.title })).toHaveAttribute("href", `/en/billing?org=${org}`);
});
