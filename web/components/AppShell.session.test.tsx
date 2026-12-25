import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterAll, beforeAll, beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { AppShell, type AppShellLabels } from "./AppShell";

const api = vi.hoisted(() => ({ get: vi.fn(), reload: vi.fn(), assign: vi.fn(), organization: "" }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/dashboard", useSearchParams: () => new URLSearchParams({ org: api.organization }) }));
vi.mock("@/lib/api/client", async original => ({ ...await original<typeof import("@/lib/api/client")>(), createManagementClient: () => ({ GET: api.get }) }));
vi.mock("./LangToggle", () => ({ LangToggle: () => null }));
vi.mock("./ThemeToggle", () => ({ ThemeToggle: () => null }));
vi.mock("./LogoutButton", () => ({ LogoutButton: () => null }));

const locationDescriptor = Object.getOwnPropertyDescriptor(window, "location");
const methods = ["showModal", "close"] as const;
const descriptors = methods.map(name => Object.getOwnPropertyDescriptor(HTMLDialogElement.prototype, name));
beforeAll(() => {
  Object.defineProperty(window, "location", { configurable: true, value: {
    origin: "https://console.fixture.invalid", href: "https://console.fixture.invalid/en/dashboard?org=00000000-0000-0000-0000-0000000000a1",
    pathname: "/en/dashboard", search: "?org=00000000-0000-0000-0000-0000000000a1", reload: api.reload, assign: api.assign,
  } });
  Object.defineProperty(HTMLDialogElement.prototype, "showModal", { configurable: true, value(this: HTMLDialogElement) { this.setAttribute("open", ""); } });
  Object.defineProperty(HTMLDialogElement.prototype, "close", { configurable: true, value(this: HTMLDialogElement) { this.removeAttribute("open"); } });
});
afterAll(() => {
  if (locationDescriptor) Object.defineProperty(window, "location", locationDescriptor);
  methods.forEach((name, index) => { const previous = descriptors[index]; if (previous) Object.defineProperty(HTMLDialogElement.prototype, name, previous); else Reflect.deleteProperty(HTMLDialogElement.prototype, name); });
});

const me = { user: { id: "00000000-0000-0000-0000-000000000001", name: "Fixture", email: "fixture@example.invalid" }, memberships: [
  { organizationID: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const },
] };
const t = getDictionary("en");
const labels: AppShellLabels = {
  wordmark: t.wordmark, nav: t.dash.nav, logout: t.dash.logout, logoutError: t.dash.logoutError,
  preview: t.dash.preview, theme: t.actions.theme, language: t.actions.language, consoleName: t.nav.userConsole,
  navigation: t.dash.navigation, closeMenu: t.dash.closeMenu, memberships: t.dash.memberships, noMemberships: t.dash.noMemberships,
  createOrg: t.dash.create.newTitle, sections: t.dash.sections,
};
const result = (data: unknown, status = 200) => ({ data, response: new Response(null, { status }) });
beforeEach(() => { vi.resetAllMocks(); window.location.pathname = "/en/dashboard"; api.organization = me.memberships[0].organizationID; api.get.mockResolvedValue(result(me)); });

const shell = (value = me) => <AppShell locale="en" me={value} labels={labels}><label>Draft<input defaultValue="preserve me" /></label></AppShell>;
function mount(value = me) { return render(shell(value)); }
function focus() { act(() => { window.dispatchEvent(new Event("focus")); }); }
// The address changes before React renders the other screen.
function history(pathname: string) { act(() => { window.location.pathname = pathname; window.dispatchEvent(new PopStateEvent("popstate")); }); }
function transition(name: string) { const event = new Event(name); Object.defineProperty(event, "persisted", { value: true }); act(() => { window.dispatchEvent(event); }); }

it("P2-D-SESSION verifies focus without losing a valid user's draft", async () => {
  let finish!: (value: unknown) => void;
  api.get.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  mount(); focus();
  expect(api.get).toHaveBeenCalledTimes(1);
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
  await act(async () => { finish(result(me)); });
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Session verification" })).not.toBeInTheDocument());
  expect(screen.getByRole("textbox", { name: "Draft" })).toHaveValue("preserve me");
});

it("P2-D-SESSION retains a retryable verification boundary on network failure", async () => {
  api.get.mockRejectedValueOnce(new TypeError("fixture offline"));
  mount(); focus();
  const retry = await screen.findByRole("button", { name: "Retry verification" });
  fireEvent.click(retry);
  await waitFor(() => expect(api.get).toHaveBeenCalledTimes(2));
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Session verification" })).not.toBeInTheDocument());
  expect(screen.getByRole("textbox", { name: "Draft" })).toHaveValue("preserve me");
});

it("P2-D-SESSION expired sessions offer fresh login without silently replacing the organization", async () => {
  api.get.mockResolvedValueOnce(result(undefined, 401));
  mount(); focus();
  const login = await screen.findByRole("link", { name: "Log in again" });
  expect(login).toHaveAttribute("href", "/en/login");
  expect(login).toHaveAttribute("target", "_blank");
  expect(api.assign).not.toHaveBeenCalled();
});

it("P2-D-SESSION changed organization roles require a fresh document", async () => {
  api.get.mockResolvedValueOnce(result({ ...me, memberships: [{ ...me.memberships[0], role: "member" }] }));
  mount(); focus();
  fireEvent.click(await screen.findByRole("button", { name: "Reload page" }));
  expect(api.reload).toHaveBeenCalledTimes(1);
});

it("P2-D-SESSION a different authenticated user cannot resume the old document", async () => {
  api.get.mockResolvedValueOnce(result({ ...me, user: { ...me.user, id: "00000000-0000-0000-0000-000000000002" } }));
  mount(); focus();
  expect(await screen.findByRole("button", { name: "Reload page" })).toBeInTheDocument();
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
});

it("P2-D-SESSION page cache restoration reloads behind a verification boundary", () => {
  mount(); transition("pagehide");
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
  transition("pageshow");
  expect(api.reload).toHaveBeenCalledTimes(1);
});

it("P2-D-SESSION a late verification cannot uncover a page that has been hidden", async () => {
  let finish!: (value: unknown) => void;
  api.get.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  mount(); focus(); transition("pagehide");
  await act(async () => { finish(result(me)); });
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
});

it.each(["pagehide", "blur"])("P2-D-SESSION a rapid return after %s starts fresh verification while the old request is settling", async event => {
  let finish!: (value: unknown) => void;
  api.get.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  api.get.mockResolvedValueOnce(result(undefined, 401));
  mount(); focus(); transition(event); focus();
  expect(api.get).toHaveBeenCalledTimes(2);
  await screen.findByRole("link", { name: "Log in again" });
  await act(async () => { finish(result(me)); });
  expect(screen.getByRole("link", { name: "Log in again" })).toBeInTheDocument();
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
});

it("P2-D-SESSION an unverified boundary cannot be dismissed with Escape", async () => {
  api.get.mockRejectedValueOnce(new TypeError("fixture offline"));
  mount(); focus();
  await screen.findByRole("button", { name: "Retry verification" });
  const dialog = screen.getByRole("dialog", { name: "Session verification" });
  const cancel = new Event("cancel", { bubbles: true, cancelable: true });
  fireEvent(dialog, cancel);
  expect(cancel.defaultPrevented).toBe(true);
  expect(within(dialog).getByRole("button", { name: "Retry verification" })).toBeInTheDocument();
});

it("P2-D-SESSION browser history navigation verifies access before showing a cached screen", async () => {
  api.get.mockResolvedValueOnce(result({ ...me, memberships: [{ ...me.memberships[0], role: "member" }] }));
  mount(); history("/en/billing");
  expect(screen.getByRole("dialog", { name: "Session verification" })).toHaveAttribute("open");
  expect(await screen.findByRole("button", { name: "Reload page" })).toBeInTheDocument();
});

it("P2-D-SESSION history navigation to another organization restarts the interrupted verification", async () => {
  const both = { ...me, memberships: [...me.memberships, { ...me.memberships[0], organizationID: "00000000-0000-0000-0000-0000000000a2", name: "Beta", slug: "beta" }] };
  api.get.mockReturnValueOnce(new Promise(() => {}));
  api.get.mockResolvedValue(result(both));
  const view = mount(both); history("/en/billing");
  api.organization = both.memberships[1].organizationID;
  view.rerender(shell(both));
  await waitFor(() => expect(screen.queryByRole("dialog", { name: "Session verification" })).not.toBeInTheDocument());
  expect(api.get).toHaveBeenCalledTimes(2);
});

it("P2-D-SESSION a link inside the same screen keeps focus and starts no verification", () => {
  mount(); history("/en/dashboard");
  expect(api.get).not.toHaveBeenCalled();
  expect(screen.queryByRole("dialog", { name: "Session verification" })).not.toBeInTheDocument();
});
