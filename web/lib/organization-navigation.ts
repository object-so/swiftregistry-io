const organizationPages = new Set([
  "dashboard", "dashboard/packages", "scopes", "dashboard/mirrors", "dashboard/signing",
  "dashboard/signing/certificates", "dashboard/signing/trust-roots", "dashboard/analytics",
  "dashboard/security", "audit", "dashboard/integrations/jfrog", "dashboard/integrations/snippets",
  "tokens", "dashboard/webhooks", "team", "sso", "billing", "settings", "account", "dashboard/notifications",
]);
const ownerPages = new Set(["tokens", "team", "audit", "sso", "billing", "settings", "dashboard/security", "dashboard/webhooks"]);

export function organizationSwitchHref(pathname: string, locale: string, organizationID: string, role: string): string {
  const prefix = `/${locale}/`;
  const path = pathname.startsWith(prefix) ? pathname.slice(prefix.length) : "";
  // Resource identifiers and checkout transactions belong to the old organization.
  const destination = organizationPages.has(path) && (!ownerPages.has(path) || role === "owner") ? path : "dashboard";
  return `${prefix}${destination}?org=${encodeURIComponent(organizationID)}`;
}
