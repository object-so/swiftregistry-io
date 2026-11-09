import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn() }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn(() => { throw new Error("legacy recovery must not list organizations"); }) }));
vi.mock("@/components/BillingCheckout", () => ({ BillingAuthorization: () => null }));
vi.mock("next/navigation", () => ({ redirect: (path: string) => { throw new Error(`redirect:${path}`); } }));

import { getSessionUser } from "@/lib/auth/session";
import SuccessPage from "./page";

const props = { params: Promise.resolve({ locale: "ko" }), searchParams: Promise.resolve({ org: "dummy-org" }) };

describe("billing return ownership", () => {
  beforeEach(() => { vi.clearAllMocks(); });

  it("uses freshly resolved session memberships without a legacy organization-list request", async () => {
    vi.mocked(getSessionUser).mockResolvedValue({ user: { id: "dummy-user", email: "dummy@example.invalid", name: "Dummy" },
      memberships: [{ organizationID: "dummy-org", slug: "dummy", name: "Dummy", role: "owner" }] });
    const result = await SuccessPage(props);
    expect(result.props).toEqual({ locale: "ko", orgId: "dummy-org" });
  });

  it("rejects missing sessions, nonowners and a different organization", async () => {
    vi.mocked(getSessionUser).mockResolvedValue(null);
    await expect(SuccessPage(props)).rejects.toThrow("redirect:/ko/login");
    for (const membership of [[], [{ organizationID: "dummy-org", slug: "dummy", name: "Dummy", role: "member" as const }],
      [{ organizationID: "other-org", slug: "other", name: "Other", role: "owner" as const }]]) {
      vi.mocked(getSessionUser).mockResolvedValue({ user: { id: "dummy-user", email: "dummy@example.invalid", name: "Dummy" }, memberships: membership });
      await expect(SuccessPage(props)).rejects.toThrow("redirect:/ko/billing");
    }
  });
});
