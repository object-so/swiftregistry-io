import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import { getDictionary } from "@/lib/i18n";
import { OrganizationDraftContext } from "./OrganizationDraft";
import { TeamManager } from "./TeamManager";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const t = getDictionary("en").team.groups;
const team = { id: "team-a", name: "Platform" };
const member = { userID: "user-a", name: "Mina", email: "mina@example.invalid", role: "member" as const };
const relation = { ...member, membershipID: "membership-from-server" };
const request = vi.mocked(accountRequest);
beforeEach(() => { vi.resetAllMocks(); });

function setup(initial = [team]) {
  const active = new Set<string>();
  const register = (id: string, dirty: boolean) => { if (dirty) active.add(id); else active.delete(id); };
  const view = render(<OrganizationDraftContext.Provider value={register}><TeamManager locale="en" orgID="org-a" initial={initial} members={[member]} labels={t} /></OrganizationDraftContext.Provider>);
  return { ...view, active };
}

it("creates a real organization-bound team and guards drafts and duplicate pending submits", async () => {
  let finish!: (value: unknown) => void;
  request.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  const view = setup([]), input = screen.getByLabelText(t.name);
  expect(screen.getByText(t.empty)).toBeInTheDocument();
  fireEvent.change(input, { target: { value: "SDK" } });
  expect(view.active.size).toBeGreaterThan(0);
  const form = input.closest("form")!;
  fireEvent.submit(form); fireEvent.submit(form);
  expect(request).toHaveBeenCalledExactlyOnceWith("en", "/api/orgs/org-a/teams", "POST", { name: "SDK" });
  expect(input).toBeDisabled();
  await act(async () => { finish({ id: "team-sdk", name: "SDK" }); });
  expect(await screen.findByRole("button", { name: /SDK/ })).toBeInTheDocument();
  await waitFor(() => expect(view.active.size).toBe(0));
  expect(input).toHaveValue("");
  expect(input).toHaveFocus();
});

it("keeps failed input and prevents retrying an old payload after editing it", async () => {
  request.mockRejectedValueOnce(new Error("fixture network failure"));
  setup([]);
  const input = screen.getByLabelText(t.name);
  fireEvent.change(input, { target: { value: "Old draft" } });
  fireEvent.submit(input.closest("form")!);
  expect(await screen.findByRole("alert")).toHaveTextContent(t.error);
  expect(input).toHaveValue("Old draft");
  expect(screen.getByRole("button", { name: t.retry })).toBeEnabled();
  fireEvent.change(input, { target: { value: "New draft" } });
  expect(screen.queryByRole("button", { name: t.retry })).not.toBeInTheDocument();
  request.mockResolvedValueOnce({ id: "new-team", name: "New draft" });
  fireEvent.submit(input.closest("form")!);
  await screen.findByRole("button", { name: /New draft/ });
  expect(request).toHaveBeenLastCalledWith("en", "/api/orgs/org-a/teams", "POST", { name: "New draft" });
});

it("validates names and keeps a conflicting name editable and focused", async () => {
  setup([]);
  const input = screen.getByLabelText(t.name);
  fireEvent.change(input, { target: { value: " Leading space" } });
  fireEvent.submit(input.closest("form")!);
  expect(screen.getByRole("alert")).toHaveTextContent(t.invalidName);
  expect(input).toHaveAttribute("aria-invalid", "true");
  expect(request).not.toHaveBeenCalled();
  fireEvent.change(input, { target: { value: "Platform" } });
  request.mockRejectedValueOnce(new ApiError(409, undefined));
  fireEvent.submit(input.closest("form")!);
  expect(await screen.findByRole("alert")).toHaveTextContent(t.nameTaken);
  expect(input).toHaveValue("Platform");
  await waitFor(() => expect(input).toHaveFocus());
});

it("adds with the custom selector and uses the authoritative returned membership ID for removal", async () => {
  request.mockResolvedValueOnce([]).mockResolvedValueOnce(undefined).mockResolvedValueOnce([relation]).mockResolvedValueOnce(undefined);
  const view = setup();
  fireEvent.click(screen.getByRole("button", { name: /Platform/ }));
  await screen.findByText(t.noMembers);
  expect(view.container.querySelector("select")).toBeNull();
  const combo = screen.getByRole("combobox", { name: t.member });
  fireEvent.keyDown(combo, { key: "ArrowDown" }); fireEvent.keyDown(combo, { key: "Enter" });
  fireEvent.click(screen.getByRole("button", { name: t.addMember }));
  await screen.findByText(member.email);
  expect(request).toHaveBeenNthCalledWith(2, "en", "/api/orgs/org-a/teams/team-a/members", "POST", { userID: member.userID });
  expect(request).toHaveBeenNthCalledWith(3, "en", "/api/orgs/org-a/teams/team-a/members");
  fireEvent.click(screen.getByRole("button", { name: t.remove }));
  const confirmation = screen.getByRole("group", { name: t.remove });
  expect(confirmation).toHaveTextContent(t.removeImpact);
  fireEvent.click(within(confirmation).getByRole("button", { name: t.remove }));
  await waitFor(() => expect(screen.queryByText(member.email)).not.toBeInTheDocument());
  expect(request).toHaveBeenLastCalledWith("en", "/api/orgs/org-a/teams/team-a/members/membership-from-server", "DELETE");
});

it("confirms deletion, supports Escape without writing and restores focus after removal", async () => {
  request.mockResolvedValueOnce(undefined);
  setup();
  const trigger = screen.getByRole("button", { name: t.delete });
  fireEvent.click(trigger);
  const confirmation = screen.getByRole("group", { name: t.delete });
  expect(confirmation).toHaveTextContent(t.deleteConfirm.replace("{name}", team.name));
  expect(within(confirmation).getByRole("button", { name: t.delete })).toHaveFocus();
  fireEvent.keyDown(confirmation, { key: "Escape" });
  expect(request).not.toHaveBeenCalled();
  expect(trigger).toHaveFocus();
  fireEvent.click(trigger);
  fireEvent.click(within(screen.getByRole("group", { name: t.delete })).getByRole("button", { name: t.delete }));
  await screen.findByText(t.empty);
  await waitFor(() => expect(screen.getByRole("heading", { name: t.title })).toHaveFocus());
  expect(request).toHaveBeenCalledExactlyOnceWith("en", "/api/orgs/org-a/teams/team-a", "DELETE");
});

it.each([401, 403, 404])("hides stale team data and releases drafts after an authorization/resource response %s", async status => {
  request.mockRejectedValueOnce(new ApiError(status, undefined));
  const view = setup();
  const input = screen.getByLabelText(t.name);
  fireEvent.change(input, { target: { value: "Draft" } });
  fireEvent.submit(input.closest("form")!);
  expect(await screen.findByRole("alert")).toHaveTextContent(t.unavailable);
  expect(screen.queryByRole("button", { name: /Platform/ })).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: t.create })).not.toBeInTheDocument();
  await waitFor(() => expect(view.active.size).toBe(0));
});

it("ignores a late result after switching to another organization", async () => {
  let finish!: (value: unknown) => void;
  request.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  const view = render(<TeamManager key="org-a" locale="en" orgID="org-a" initial={[]} members={[member]} labels={t} />);
  const input = screen.getByLabelText(t.name);
  fireEvent.change(input, { target: { value: "Alpha draft" } });
  fireEvent.submit(input.closest("form")!);
  view.rerender(<TeamManager key="org-b" locale="en" orgID="org-b" initial={[{ id: "beta", name: "Beta team" }]} members={[]} labels={t} />);
  await act(async () => { finish({ id: "alpha", name: "Alpha draft" }); });
  expect(screen.getByRole("button", { name: /Beta team/ })).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: /Alpha draft/ })).not.toBeInTheDocument();
  expect(screen.getByLabelText(t.name)).toHaveValue("");
});

it("retries a failed member read without presenting it as an empty collection", async () => {
  request.mockRejectedValueOnce(new Error("fixture read failure")).mockResolvedValueOnce([]);
  setup();
  fireEvent.click(screen.getByRole("button", { name: /Platform/ }));
  await screen.findByRole("alert");
  expect(screen.queryByText(t.noMembers)).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: t.retry }));
  await screen.findByText(t.noMembers);
  expect(request).toHaveBeenCalledTimes(2);
});

it("restores the disclosure focus when its member request finishes", async () => {
  let finish!: (value: unknown) => void;
  request.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  setup();
  const toggle = screen.getByRole("button", { name: /Platform/ });
  toggle.focus(); fireEvent.click(toggle);
  await act(async () => { finish([]); });
  expect(toggle).toHaveFocus();
});

it("does not steal focus after the user moves out of a pending Team request", async () => {
  let finish!: (value: unknown) => void;
  request.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<><button>Other section</button><TeamManager locale="en" orgID="org-a" initial={[team]} members={[member]} labels={t} /></>);
  const toggle = screen.getByRole("button", { name: /Platform/ });
  toggle.focus(); fireEvent.click(toggle);
  const outside = screen.getByRole("button", { name: "Other section" }); outside.focus();
  await act(async () => { finish([]); });
  expect(outside).toHaveFocus();
});
