import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { useState } from "react";
import { afterAll, beforeAll, beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { AppShell, type AppShellLabels } from "./AppShell";
import { useOrganizationDraft } from "./OrganizationDraft";
import { TokenManager } from "./TokenManager";
import { TeamInvitations } from "./TeamInvitations";
import { SSOSettings } from "./SSOSettings";
import { AccountSettings, OrganizationSettings } from "./AccountSettings";
import { BillingActions } from "./BillingActions";
import { accountRequest, type AccountStatus } from "@/lib/api/account";

const search = vi.hoisted(() => vi.fn());
vi.mock("next/navigation", () => ({ usePathname: () => "/en/dashboard", useSearchParams: search, useRouter: () => ({ refresh: vi.fn(), replace: vi.fn() }) }));
vi.mock("./LangToggle", () => ({ LangToggle: () => null }));
vi.mock("./ThemeToggle", () => ({ ThemeToggle: () => null }));
vi.mock("./LogoutButton", () => ({ LogoutButton: () => null }));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));

const t = getDictionary("en");
const labels: AppShellLabels = {
  wordmark: t.wordmark, nav: t.dash.nav, logout: t.dash.logout, logoutError: t.dash.logoutError,
  preview: t.dash.preview, theme: t.actions.theme, language: t.actions.language,
  consoleName: t.nav.userConsole, navigation: t.dash.navigation, closeMenu: t.dash.closeMenu,
  memberships: t.dash.memberships, noMemberships: t.dash.noMemberships, createOrg: t.dash.create.newTitle, sections: t.dash.sections,
};
const alpha = { organizationID: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const beta = { organizationID: "00000000-0000-0000-0000-0000000000b1", name: "Beta", slug: "beta", role: "member" as const };
const me = { user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" }, memberships: [alpha, beta] };
const accountStatus: AccountStatus = { userID: me.user.id, totpEnabled: false, hasPassword: true, passkeys: [],
  passwordReauthenticationAllowed: true, ssoEnforced: false, emergencyMethodsRequired: false,
  availableProviders: [], connections: [], ssoConnections: [] };
const dialogMethods = ["showModal", "close"] as const;
const originalDialogMethods = dialogMethods.map(name => Object.getOwnPropertyDescriptor(HTMLDialogElement.prototype, name));

// jsdom has no native modal lifecycle; browser tests verify its focus boundary.
beforeAll(() => {
  Object.defineProperty(HTMLDialogElement.prototype, "showModal", { configurable: true, value(this: HTMLDialogElement) { this.setAttribute("open", ""); } });
  Object.defineProperty(HTMLDialogElement.prototype, "close", { configurable: true, value(this: HTMLDialogElement) { this.removeAttribute("open"); } });
});
afterAll(() => dialogMethods.forEach((name, index) => {
  const descriptor = originalDialogMethods[index];
  if (descriptor) Object.defineProperty(HTMLDialogElement.prototype, name, descriptor);
  else Reflect.deleteProperty(HTMLDialogElement.prototype, name);
}));

beforeEach(() => { vi.clearAllMocks(); vi.mocked(accountRequest).mockReset().mockResolvedValue(undefined); search.mockReturnValue(new URLSearchParams()); });

it("P2-D-SHELL displays the URL organization in a custom selector", () => {
  search.mockReturnValue(new URLSearchParams({ org: beta.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>content</AppShell>);
  const side = within(screen.getByRole("complementary"));
  expect(side.getByRole("combobox", { name: t.dash.memberships })).toHaveTextContent("Beta");
});

it("P2-D-SHELL preserves the organization in console navigation", () => {
  search.mockReturnValue(new URLSearchParams({ org: beta.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>content</AppShell>);
  const nav = within(screen.getByRole("navigation", { name: t.dash.navigation }));
  expect(nav.getByRole("link", { name: t.dash.nav.packages })).toHaveAttribute("href", `/en/dashboard/packages?org=${beta.organizationID}`);
});

it("P2-D-SHELL never presents a first organization as selected when the URL has none", () => {
  render(<AppShell locale="en" me={me} labels={labels}>content</AppShell>);
  const side = within(screen.getByRole("complementary"));
  const selector = side.getByRole("combobox", { name: t.dash.memberships });
  expect(selector).toHaveTextContent(t.dash.memberships);
  expect(selector).not.toHaveTextContent("Alpha");
  expect(selector).not.toHaveTextContent("Beta");
});

function DraftFixture() {
  const [value, setValue] = useState("");
  useOrganizationDraft(value !== "");
  return <label>Draft name<input value={value} onChange={event => setValue(event.target.value)} /></label>;
}

function selectBetaWithDraft() {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}><DraftFixture /></AppShell>);
  fireEvent.change(screen.getByRole("textbox", { name: "Draft name" }), { target: { value: "keep this draft" } });
  selectBeta();
}

function selectBeta() {
  fireEvent.click(within(screen.getByRole("complementary")).getByRole("combobox", { name: t.dash.memberships }));
  fireEvent.click(screen.getByRole("option", { name: "Beta · beta" }));
}

function PendingBillingFixture() { useOrganizationDraft(true, false); return <p>Pending billing</p>; }
it("P2-D-BILLING-SWITCH protects organization switching without intercepting the provider redirect", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}><PendingBillingFixture /></AppShell>);
  const event = new Event("beforeunload", { cancelable: true });
  fireEvent(window, event);
  expect(event.defaultPrevented).toBe(false);
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL asks before abandoning an organization draft", () => {
  selectBetaWithDraft();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
  expect(screen.getByRole("textbox", { name: "Draft name" })).toHaveValue("keep this draft");
});

it("P2-D-SHELL cancel preserves both the organization and unsaved form", () => {
  selectBetaWithDraft();
  fireEvent.click(within(screen.getByRole("dialog", { name: "Switch to Beta?" })).getByRole("button", { name: "Keep editing" }));
  expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
  expect(within(screen.getByRole("complementary")).getByRole("combobox", { name: t.dash.memberships })).toHaveTextContent("Alpha");
  expect(screen.getByRole("textbox", { name: "Draft name" })).toHaveValue("keep this draft");
});

it("P2-D-SHELL protects an actual token draft", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <TokenManager locale="en" orgId={alpha.organizationID} initial={[]} labels={{ ...t.tokens,
      copy: t.codeBlock.copy, copied: t.codeBlock.copied, failed: t.codeBlock.failed, region: t.codeBlock.region }} />
  </AppShell>);
  fireEvent.change(screen.getByRole("textbox", { name: t.tokens.nameLabel }), { target: { value: "CI publish" } });
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL protects a custom invitation role selection", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <TeamInvitations locale="en" orgID={alpha.organizationID} initial={[]} labels={t.team} />
  </AppShell>);
  fireEvent.click(screen.getByRole("combobox", { name: t.team.role }));
  fireEvent.click(screen.getByRole("option", { name: t.team.roles.admin }));
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL protects an actual SSO configuration edit", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <SSOSettings locale="en" orgID={alpha.organizationID} labels={t.sso} initial={{
      protocol: "oidc", enabled: false, enforced: false, issuer: "https://issuer.fixture.invalid", client_id: "fixture",
      discovery_url: "https://issuer.fixture.invalid/.well-known/openid-configuration", allowed_domains: ["fixture.invalid"], has_client_secret: false,
    }} />
  </AppShell>);
  fireEvent.click(screen.getByRole("button", { name: t.sso.configure }));
  fireEvent.change(screen.getByRole("textbox", { name: t.sso.issuer }), { target: { value: "https://changed.fixture.invalid" } });
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL protects an organization name edit", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <OrganizationSettings locale="en" org={{ id: alpha.organizationID, name: alpha.name, slug: alpha.slug }} labels={t.settings} />
  </AppShell>);
  fireEvent.change(screen.getByRole("textbox", { name: t.settings.name }), { target: { value: "Renamed Alpha" } });
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL protects a personal profile draft during an organization switch", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <AccountSettings locale="en" user={me.user} initial={accountStatus} labels={t.account} methodLabels={t.accountMethods} />
  </AppShell>);
  fireEvent.change(screen.getByRole("textbox", { name: t.account.name }), { target: { value: "Changed fixture" } });
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

it("P2-D-SHELL protects an open billing cancellation decision", () => {
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}><BillingActions locale="en" orgId={alpha.organizationID} /></AppShell>);
  fireEvent.click(screen.getByRole("button", { name: t.billing.cancel }));
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});

async function renderAccount() {
  vi.mocked(accountRequest).mockImplementation(async (_locale, path, method, body, options) => {
    if (path.startsWith("/api/account")) expect(options?.expectedUserID).toBe(me.user.id);
    if (path === "/api/account/reauth/password") return { intentID: (body as { intent: { id: string } }).intent.id.toUpperCase(), expiresAt: new Date(Date.now() + 120_000).toISOString() };
    if (path === "/api/account" && (method ?? "GET") === "GET") return accountStatus;
    return undefined;
  });
  search.mockReturnValue(new URLSearchParams({ org: alpha.organizationID }));
  render(<AppShell locale="en" me={me} labels={labels}>
    <AccountSettings locale="en" user={me.user} initial={accountStatus} labels={t.account} methodLabels={t.accountMethods} />
  </AppShell>);
  const start = screen.getByRole("button", { name: t.account.changePassword });
  await waitFor(() => expect(start).not.toBeDisabled()); fireEvent.click(start);
  fireEvent.click(screen.getByRole("button", { name: t.accountMethods.verifyPassword }));
  const current = within(screen.getByRole("dialog", { name: t.account.changePassword })).getByLabelText(t.account.currentPassword);
  fireEvent.change(current, { target: { value: "Current-Fixture-Only-584" } });
  fireEvent.submit(current.closest("form")!);
  const next = await screen.findByLabelText(t.account.newPassword), form = next.closest("form")!;
  fireEvent.change(within(form).getByLabelText(t.account.newPassword), { target: { value: "New-Fixture-Only-584" } });
  return form;
}

it("P2-D-SHELL saving one account form preserves another form's draft guard", async () => {
  const form = await renderAccount();
  fireEvent.change(screen.getByRole("textbox", { name: t.account.name }), { target: { value: "Unsaved profile" } });
  fireEvent.submit(form);
  await waitFor(() => expect(screen.getByRole("status")).toHaveTextContent(t.account.passwordSaved));
  expect(accountRequest).toHaveBeenCalledWith("en", "/api/account/password", "POST", { intentID: expect.any(String), new: "New-Fixture-Only-584" }, { signal: expect.any(AbortSignal), expectedUserID: me.user.id });
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
  expect(screen.getByRole("textbox", { name: t.account.name })).toHaveValue("Unsaved profile");
});

it("P2-D-SHELL preserves account input edited while its prior submission is pending", async () => {
  let resolve!: () => void;
  const form = await renderAccount();
  vi.mocked(accountRequest).mockReturnValueOnce(new Promise<void>(done => { resolve = done; }));
  fireEvent.submit(form);
  fireEvent.change(within(form).getByLabelText(t.account.newPassword), { target: { value: "Later-Fixture-Only-584" } });
  await act(async () => { resolve(); });
  await waitFor(() => expect(screen.getByRole("status")).toHaveTextContent(t.accountMethods.changedDuringRequest));
  expect(within(form).getByRole("button", { name: t.account.changePassword })).toBeDisabled();
  expect(within(form).getByLabelText(t.account.newPassword)).toHaveValue("Later-Fixture-Only-584");
  selectBeta();
  expect(screen.getByRole("dialog", { name: "Switch to Beta?" })).toBeInTheDocument();
});
