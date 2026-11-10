import { expect, it } from "vitest";
import { organizationSwitchHref } from "./organization-navigation";

const id = "00000000-0000-0000-0000-0000000000b1";

it.each(["ko", "en", "ja"])("keeps an accessible screen in the target organization (%s)", locale => {
  expect(organizationSwitchHref(`/${locale}/dashboard/packages`, locale, id, "member"))
    .toBe(`/${locale}/dashboard/packages?org=${id}`);
});

it.each(["tokens", "team", "audit", "sso", "billing", "settings", "dashboard/security", "dashboard/webhooks"])(
  "uses the target membership role for %s", path => {
    expect(organizationSwitchHref(`/en/${path}`, "en", id, "member")).toBe(`/en/dashboard?org=${id}`);
    expect(organizationSwitchHref(`/en/${path}`, "en", id, "admin")).toBe(`/en/dashboard?org=${id}`);
    expect(organizationSwitchHref(`/en/${path}`, "en", id, "owner")).toBe(`/en/${path}?org=${id}`);
  },
);

it.each([
  "dashboard/packages/old/kit", "dashboard/signing/certificates/old-id", "dashboard/signing/releases/old-org/old/kit",
  "billing/checkout", "billing/checkout/success", "billing/checkout/fail", "dashboard/new", "dashboardevil",
])("returns to the target overview instead of reusing %s", path => {
  expect(organizationSwitchHref(`/en/${path}`, "en", id, "owner")).toBe(`/en/dashboard?org=${id}`);
});

it("does not turn an unexpected pathname into an external navigation", () => {
  expect(organizationSwitchHref("https://attacker.invalid", "en", id, "owner")).toBe(`/en/dashboard?org=${id}`);
  expect(organizationSwitchHref("/ja/dashboard", "en", id, "owner")).toBe(`/en/dashboard?org=${id}`);
});
