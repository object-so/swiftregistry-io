import { describe, expect, it, vi } from "vitest";

vi.mock("next/navigation", () => ({
  notFound: () => { throw new Error("not-found"); },
  redirect: (path: string) => { throw new Error(`redirect:${path}`); },
}));

import { organizationForPage, ownerOrganizationForPage, selectedOrganization } from "./organization";

const alpha = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "member" as const };
const beta = { id: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "owner" as const };

describe("selectedOrganization", () => {
  it("leaves an absent selection unset even when another organization is owned", () => {
    expect(selectedOrganization([alpha, beta], undefined)).toBeNull();
    expect(selectedOrganization([], undefined)).toBeNull();
  });

  it("returns the selected membership and preserves its actual role and identifier", () => {
    expect(selectedOrganization([alpha, beta], alpha.id.toUpperCase())).toBe(alpha);
    expect(selectedOrganization([{ ...beta, id: beta.id.toUpperCase() }], beta.id)?.id).toBe(beta.id.toUpperCase());
  });

  it.each(["", "alpha", "../alpha", `${alpha.id} `, "00000000-0000-0000-0000-0000000000ff", [alpha.id], [alpha.id, beta.id]])(
    "rejects malformed, repeated, or unavailable selection %j without fallback", query => {
      expect(() => selectedOrganization([alpha, beta], query)).toThrow("not-found");
    },
  );

  it("rejects an identifier after its membership has been removed", () => {
    expect(() => selectedOrganization([beta], alpha.id)).toThrow("not-found");
  });
});

describe("ownerOrganizationForPage", () => {
  it("allows current non-owner roles on an ordinary organization page", () => {
    expect(organizationForPage([alpha, beta], alpha.id, "en", "dashboard/packages")).toBe(alpha);
    expect(organizationForPage([{ ...alpha, role: "admin" }, beta], alpha.id, "en", "dashboard/packages")?.role).toBe("admin");
  });
  it("keeps the no-membership state without querying an arbitrary organization", () => {
    expect(ownerOrganizationForPage([], undefined, "en", "tokens")).toBeNull();
  });

  it("canonicalizes a single membership into an explicit URL", () => {
    expect(() => ownerOrganizationForPage([beta], undefined, "ja", "tokens"))
      .toThrow(`redirect:/ja/tokens?org=${beta.id}`);
  });

  it("sends multiple memberships to organization selection instead of choosing the first owner", () => {
    expect(() => ownerOrganizationForPage([alpha, beta], undefined, "ko", "team"))
      .toThrow("redirect:/ko/dashboard");
  });

  it("denies a selected non-owner without substituting another organization", () => {
    expect(() => ownerOrganizationForPage([alpha, beta], alpha.id, "en", "billing"))
      .toThrow("not-found");
  });
});
