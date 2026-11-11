import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { accountRequest } from "@/lib/api/account";
import { TokenManager } from "./TokenManager";
import { ApiError } from "@/lib/api/client";
import { OrganizationDraftContext } from "./OrganizationDraft";

const api = vi.hoisted(() => ({ GET: vi.fn(), POST: vi.fn(), DELETE: vi.fn() }));
vi.mock("@/lib/api/client", async () => ({
  ...await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client"), createManagementClient: () => api,
}));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
afterEach(() => { cleanup(); vi.resetAllMocks(); });
const orgID = "00000000-0000-0000-0000-0000000000a1";
const packageID = "00000000-0000-0000-0000-0000000000d1";
const account = { id: "00000000-0000-0000-0000-0000000000f1", name: "Release automation", disabled: false };
const base = `/api/orgs/${orgID}/service-accounts`;
const dictionary = getDictionary("en"), t = dictionary.serviceAccounts;
const credential = { id: "00000000-0000-0000-0000-0000000000c1", serviceAccountID: account.id,
  scopes: ["package:read", "package:publish"], packages: [{ packageID, permission: "publish" }], hasSuccessor: false,
  expiresAt: new Date(Date.now() + 86400000).toISOString(), revokedAt: null };
const issued = { credential: { ...credential, id: "00000000-0000-0000-0000-0000000000c2" }, token: "swr_sa_" + "F".repeat(43) };
beforeEach(() => {
  api.POST.mockResolvedValue({ data: { id: "human-token", name: "Human CI", token: "swr_human_fixture_not_real",
    scopes: ["package:read"], packages: [{ packageID, permission: "read" }] }, response: new Response(null, { status: 201 }) });
});

function workspaceElement(id = orgID) {
  return <><TokenManager key={id} locale="en" orgId={id} initial={[]} initialPackages={id === orgID ? [{ id: packageID, scope: "access", name: "kit" }] : []}
    labels={{ ...dictionary.tokens, ...dictionary.codeBlock }} serviceAccountLabels={t} /><button type="button">Outside workspace</button></>;
}
function workspace() { return render(workspaceElement()); }
async function issueForm() {
  const region = await screen.findByRole("region", { name: t.title });
  fireEvent.click(await within(region).findByRole("button", { name: t.view }));
  await within(region).findByText(t.noCredentials);
  fireEvent.click(within(region).getByRole("button", { name: t.issue }));
  const form = within(region).getByRole("form", { name: t.issue });
  fireEvent.click(within(form).getByRole("checkbox", { name: "access.kit" }));
  fireEvent.click(within(form).getByRole("combobox", { name: t.packages + ": access.kit" }));
  fireEvent.click(screen.getByRole("option", { name: t.publish }));
  return { region, form };
}

describe("organization service account management", () => {
  it("connects the owner token workspace to account creation and credential metadata", async () => {
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => method === "POST" && path === base ? account : []);
    workspace();
    const region = await screen.findByRole("region", { name: t.title });
    await within(region).findByText(t.empty);
    fireEvent.change(within(region).getByLabelText(t.name), { target: { value: account.name } });
    fireEvent.click(within(region).getByRole("button", { name: t.create }));
    await within(region).findByRole("heading", { name: account.name });
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", base, "POST", { name: account.name }));
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", `${base}/${account.id}/credentials`));
  });
  it("issues only explicit package caps and minimum scopes, then discards the one-time secret", async () => {
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => method === "POST" ? issued : path === base ? [account] : []);
    workspace();
    const { region, form } = await issueForm();
    fireEvent.click(within(form).getByRole("button", { name: t.issue }));
    const key = await within(region).findByRole("region", { name: t.oneTime });
    expect(key).toHaveTextContent(issued.token);
    await waitFor(() => expect(within(key).getByRole("button", { name: dictionary.codeBlock.copy })).toHaveFocus());
    expect(accountRequest).toHaveBeenCalledWith("en", `${base}/${account.id}/credentials`, "POST", {
      scopes: ["package:read", "package:publish"], packages: [{ packageID, permission: "publish" }], expiresAt: undefined,
    });
    fireEvent.click(within(key).getByRole("button", { name: t.close }));
    expect(screen.queryByText(issued.token)).not.toBeInTheDocument();
    expect(JSON.stringify(vi.mocked(accountRequest).mock.calls)).not.toContain(issued.token);
  });
  it("rotates with an explicit overlap and a fresh default lifetime without expanding caps", async () => {
    let reads = 0;
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
      if (method === "POST") return issued;
      if (path === base) return [account];
      return ++reads === 1 ? [credential] : [{ ...credential, hasSuccessor: true }, issued.credential];
    });
    workspace();
    const region = await screen.findByRole("region", { name: t.title });
    fireEvent.click(await within(region).findByRole("button", { name: t.view }));
    fireEvent.click(await within(region).findByRole("button", { name: t.rotate }));
    const confirm = within(region).getByRole("alertdialog", { name: t.rotate });
    fireEvent.click(within(confirm).getByRole("combobox", { name: t.overlap }));
    fireEvent.click(screen.getByRole("option", { name: t.overlapDay }));
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "POST")).toHaveLength(0);
    fireEvent.click(within(confirm).getByRole("button", { name: t.rotate }));
    await within(region).findByText(issued.token);
    expect(accountRequest).toHaveBeenCalledWith("en", `${base}/${account.id}/credentials/${credential.id}/rotate`, "POST", { overlapSeconds: 86400, expiresAt: undefined });
    fireEvent.click(within(region).getByRole("button", { name: t.close }));
    await within(region).findByText(t.rotated);
    expect(within(region).getAllByRole("button", { name: t.rotate }).filter(button => !(button as HTMLButtonElement).disabled)).toHaveLength(1);
  });
  it("allows revoking a credential while its account is suspended", async () => {
    let reads = 0;
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
      if (method === "DELETE") return undefined;
      return path === base ? [{ ...account, disabled: true }] : ++reads === 1 ? [credential] : [{ ...credential, revokedAt: new Date().toISOString() }];
    });
    workspace();
    const region = await screen.findByRole("region", { name: t.title });
    fireEvent.click(await within(region).findByRole("button", { name: t.view }));
    const revoke = await within(region).findByRole("button", { name: t.revoke });
    expect(revoke).toBeEnabled();
    expect(within(region).getByRole("button", { name: t.rotate })).toBeDisabled();
    fireEvent.click(revoke);
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "DELETE")).toHaveLength(0);
    fireEvent.click(within(within(region).getByRole("alertdialog")).getByRole("button", { name: t.revoke }));
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", `${base}/${account.id}/credentials/${credential.id}`, "DELETE"));
    await within(region).findByText(t.revoked);
  });
  it("confirms reactivation and does not reactivate on cancellation", async () => {
    vi.mocked(accountRequest).mockImplementation(async (_locale, _path, method) => method === "PATCH" ? account : [{ ...account, disabled: true }]);
    workspace();
    const region = await screen.findByRole("region", { name: t.title });
    const activate = await within(region).findByRole("button", { name: t.reactivate });
    fireEvent.click(activate);
    fireEvent.click(within(within(region).getByRole("alertdialog")).getByRole("button", { name: t.cancel }));
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "PATCH")).toHaveLength(0);
    expect(activate).toHaveFocus();
    fireEvent.click(activate);
    fireEvent.click(within(within(region).getByRole("alertdialog")).getByRole("button", { name: t.reactivate }));
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", `${base}/${account.id}`, "PATCH", { disabled: false }));
    expect(await within(region).findByRole("button", { name: t.suspend })).toBeEnabled();
  });
  it.each([422, 503])("distinguishes an input rejection from an uncertain write (%s)", async status => {
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
      if (method === "POST") throw new ApiError(status, undefined);
      return path === base ? [account] : [];
    });
    workspace();
    const { region, form } = await issueForm();
    fireEvent.click(within(form).getByRole("button", { name: t.issue }));
    expect(await within(region).findByRole("alert")).toHaveTextContent(status === 422 ? t.invalid : t.uncertain);
    expect(within(form).getByRole("checkbox", { name: "access.kit" })).toBeChecked();
    if (status === 422) expect(within(form).getByRole("button", { name: t.issue })).toBeEnabled();
    else expect(within(form).getByRole("button", { name: t.issue })).toBeDisabled();
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "POST")).toHaveLength(1);
  });
  it("removes a human one-time secret when a service request loses owner access", async () => {
    vi.mocked(accountRequest).mockImplementation(async (_locale, path) => {
      if (path === base) return [account];
      throw new ApiError(403, undefined);
    });
    workspace();
    fireEvent.change(screen.getByRole("textbox", { name: dictionary.tokens.nameLabel }), { target: { value: "Human CI" } });
    fireEvent.click(screen.getByRole("checkbox", { name: "access.kit" }));
    fireEvent.click(screen.getByRole("button", { name: dictionary.tokens.create }));
    await screen.findByText("swr_human_fixture_not_real");
    const region = await screen.findByRole("region", { name: t.title });
    fireEvent.click(await within(region).findByRole("button", { name: t.view }));
    await waitFor(() => expect(screen.queryByText("swr_human_fixture_not_real")).not.toBeInTheDocument());
    expect(screen.queryByRole("region", { name: t.title })).not.toBeInTheDocument();
    expect(screen.getByRole("alert")).toHaveTextContent(dictionary.tokens.accessLost);
  });
  it("does not misrepresent a failed account lookup as an empty list", async () => {
    vi.mocked(accountRequest).mockRejectedValue(new ApiError(503, undefined));
    workspace();
    const region = await screen.findByRole("region", { name: t.title });
    await within(region).findByRole("alert");
    expect(within(region).queryByText(t.empty)).not.toBeInTheDocument();
    expect(within(region).queryByLabelText(t.name)).not.toBeInTheDocument();
  });
  it("ignores a late issued secret after switching organization", async () => {
    let finish!: (value: unknown) => void;
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
      if (method === "POST") return new Promise(resolve => { finish = resolve; });
      return path === base ? [account] : [];
    });
    const view = workspace();
    const { form } = await issueForm();
    fireEvent.click(within(form).getByRole("button", { name: t.issue }));
    await waitFor(() => expect(finish).toBeTypeOf("function"));
    view.rerender(workspaceElement("00000000-0000-0000-0000-0000000000b1"));
    await act(async () => { finish(issued); });
    expect(screen.queryByText(issued.token)).not.toBeInTheDocument();
  });
  it("does not steal focus moved outside the service account area during issuance", async () => {
    let finish!: (value: unknown) => void;
    vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
      if (method === "POST") return new Promise(resolve => { finish = resolve; });
      return path === base ? [account] : [];
    });
    workspace();
    const { form } = await issueForm();
    fireEvent.click(within(form).getByRole("button", { name: t.issue }));
    await waitFor(() => expect(finish).toBeTypeOf("function"));
    const outside = screen.getByRole("button", { name: "Outside workspace" }); outside.focus();
    await act(async () => { finish(issued); });
    await screen.findByText(issued.token);
    expect(outside).toHaveFocus();
  });
  it("discards a late human credential response and pending draft after service authorization loss", async () => {
    let finish!: (value: unknown) => void;
    const readSecret = vi.fn(() => "swr_late_human_fixture_not_real");
    api.POST.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    vi.mocked(accountRequest).mockImplementation(async (_locale, path) => {
      if (path === base) return [account];
      throw new ApiError(403, undefined);
    });
    const active = new Set<string>();
    render(<OrganizationDraftContext.Provider value={(id, dirty) => { if (dirty) active.add(id); else active.delete(id); }}>{workspaceElement()}</OrganizationDraftContext.Provider>);
    fireEvent.change(screen.getByRole("textbox", { name: dictionary.tokens.nameLabel }), { target: { value: "Pending human" } });
    fireEvent.click(screen.getByRole("checkbox", { name: "access.kit" }));
    fireEvent.click(screen.getByRole("button", { name: dictionary.tokens.create }));
    await waitFor(() => expect(finish).toBeTypeOf("function"));
    const region = await screen.findByRole("region", { name: t.title });
    fireEvent.click(await within(region).findByRole("button", { name: t.view }));
    await waitFor(() => expect(screen.queryByRole("region", { name: t.title })).not.toBeInTheDocument());
    const draftsAfterLoss = active.size;
    await act(async () => { finish({ data: { id: "late-human", name: "Pending human", scopes: ["package:read"], packages: [],
      get token() { return readSecret(); } }, response: new Response(null, { status: 201 }) }); });
    expect(readSecret).not.toHaveBeenCalled();
    expect(draftsAfterLoss).toBe(0);
    expect(screen.queryByText("swr_late_human_fixture_not_real")).not.toBeInTheDocument();
  });
});
