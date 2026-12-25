import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { accountRequest } from "@/lib/api/account";
import { dashboardRequest } from "@/lib/api/dashboard-signing";
import { PackagesManager } from "./PackagesManager";
import { ApiError } from "@/lib/api/client";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
vi.mock("@/lib/api/dashboard-signing", () => ({ dashboardRequest: vi.fn() }));
afterEach(() => { cleanup(); vi.resetAllMocks(); });
const t = getDictionary("en").dash.packageManagement;
const subject = { subjectType: "team", subjectID: "team-a", name: "Release engineers", disabled: false };
const grant = { id: "grant-a", subjectType: "team", subjectID: "team-a", permission: "read" };
const base = "/api/orgs/org-a/packages/access/kit/grants";

function setup(role: "owner" | "admin" | "member") {
  vi.mocked(dashboardRequest).mockResolvedValue({ scope: "access", name: "kit", visibility: "private", versions: [] });
  vi.mocked(accountRequest).mockImplementation(async (_locale, path, method) => {
    if (path.endsWith("package-grant-subjects")) return [subject];
    if (!method || method === "GET") return [grant];
    return undefined;
  });
  return render(<PackagesManager locale="en" t={t} orgs={[{ id: "org-a", name: "Access", slug: "access", role }]} target={{ scope: "access", name: "kit" }} />);
}

describe("package grant management", () => {
  for (const role of ["owner", "admin"] as const) it(`connects ${role} to current grants and confirms revocation`, async () => {
    setup(role);
    const section = await screen.findByRole("region", { name: t.access.title });
    await within(section).findByText("Release engineers");
    fireEvent.click(within(section).getByRole("button", { name: t.access.revoke }));
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "DELETE")).toHaveLength(0);
    const confirm = within(section).getByRole("alertdialog");
    expect(confirm).toHaveTextContent("access.kit");
    expect(confirm).toHaveTextContent("Release engineers");
    fireEvent.click(within(confirm).getByRole("button", { name: t.access.confirm }));
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", `${base}/team/team-a`, "DELETE", undefined));
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "DELETE")).toHaveLength(1);
    expect(accountRequest).toHaveBeenCalledWith("en", "/api/orgs/org-a/package-grant-subjects");
  });
  it("does not request or render management data for an organization member", async () => {
    setup("member");
    await screen.findByRole("heading", { name: "access.kit" });
    expect(screen.queryByRole("region", { name: t.access.title })).not.toBeInTheDocument();
    expect(accountRequest).not.toHaveBeenCalled();
  });
  it("requires an explicit subject, sends the selected cap and rereads after saving", async () => {
    setup("owner");
    const section = await screen.findByRole("region", { name: t.access.title });
    await within(section).findByText("Release engineers");
    expect(within(section).getByRole("button", { name: t.access.save })).toBeDisabled();
    fireEvent.click(within(section).getByRole("combobox", { name: t.access.subject }));
    fireEvent.click(screen.getByRole("option", { name: "Release engineers · Team" }));
    fireEvent.click(within(section).getByRole("combobox", { name: t.access.permission }));
    fireEvent.click(screen.getByRole("option", { name: t.access.publish }));
    fireEvent.click(within(section).getByRole("button", { name: t.access.save }));
    await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", `${base}/team/team-a`, "PUT", { permission: "publish" }));
    await waitFor(() => expect(vi.mocked(accountRequest).mock.calls.filter(call => call[1] === base).length).toBe(2));
  });
  for (const status of [401, 403, 404]) it(`hides the package and grant data after access loss (${status})`, async () => {
    setup("owner");
    const section = await screen.findByRole("region", { name: t.access.title });
    await within(section).findByText("Release engineers");
    vi.mocked(accountRequest).mockRejectedValueOnce(new ApiError(status, undefined));
    fireEvent.click(within(section).getByRole("button", { name: t.access.revoke }));
    fireEvent.click(within(section).getByRole("button", { name: t.access.confirm }));
    await waitFor(() => expect(screen.queryByRole("heading", { name: "access.kit" })).not.toBeInTheDocument());
    expect(screen.queryByText("Release engineers")).not.toBeInTheDocument();
    expect(screen.queryByRole("combobox", { name: t.access.subject })).not.toBeInTheDocument();
    expect(screen.getByRole("alert")).toHaveTextContent(t.access.unavailable);
  });
  it("distinguishes a failed subject lookup from no direct grants and reloads before another write", async () => {
    setup("owner");
    vi.mocked(accountRequest).mockRejectedValueOnce(new Error("fixture offline"));
    const section = await screen.findByRole("region", { name: t.access.title });
    // 아무것도 바꾸지 않았으므로 변경 실패가 아니라 조회 실패를 알린다.
    expect(await within(section).findByRole("alert")).toHaveTextContent(t.access.loadError);
    expect(within(section).queryByText(t.access.empty)).not.toBeInTheDocument();
    expect(within(section).queryByRole("button", { name: t.access.save })).not.toBeInTheDocument();
    fireEvent.click(within(section).getByRole("button", { name: t.access.retry }));
    await within(section).findByText("Release engineers");
  });
  it("cancels revocation without writing and restores focus after controls are enabled", async () => {
    setup("owner");
    const section = await screen.findByRole("region", { name: t.access.title });
    const revoke = await within(section).findByRole("button", { name: t.access.revoke });
    fireEvent.click(revoke);
    const cancel = within(section).getByRole("button", { name: t.access.cancel });
    expect(cancel).toHaveFocus();
    fireEvent.keyDown(cancel, { key: "Escape" });
    expect(within(section).queryByRole("alertdialog")).not.toBeInTheDocument();
    expect(revoke).toHaveFocus();
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "DELETE")).toHaveLength(0);
  });
  for (const status of [422, 503]) it(`handles known rejection versus uncertain write (${status})`, async () => {
    setup("owner");
    const section = await screen.findByRole("region", { name: t.access.title });
    await within(section).findByText("Release engineers");
    fireEvent.click(within(section).getByRole("combobox", { name: t.access.subject }));
    fireEvent.click(screen.getByRole("option", { name: "Release engineers · Team" }));
    fireEvent.click(within(section).getByRole("combobox", { name: t.access.permission }));
    fireEvent.click(screen.getByRole("option", { name: t.access.publish }));
    vi.mocked(accountRequest).mockRejectedValueOnce(new ApiError(status, undefined));
    fireEvent.click(within(section).getByRole("button", { name: t.access.save }));
    const alert = await within(section).findByRole("alert");
    expect(alert).toHaveTextContent(status === 422 ? t.access.invalid : t.access.error);
    if (status === 422) {
      expect(within(section).getByRole("combobox", { name: t.access.subject })).toHaveTextContent("Release engineers");
      expect(within(section).getByRole("combobox", { name: t.access.permission })).toHaveTextContent(t.access.publish);
    } else expect(within(section).queryByRole("button", { name: t.access.save })).not.toBeInTheDocument();
    expect(vi.mocked(accountRequest).mock.calls.filter(call => call[2] === "PUT")).toHaveLength(1);
  });
});
