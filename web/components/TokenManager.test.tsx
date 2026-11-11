import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { TokenManager } from "./TokenManager";

const api = vi.hoisted(() => ({ GET: vi.fn(), POST: vi.fn(), DELETE: vi.fn() }));
vi.mock("@/lib/api/client", async () => ({
  ...await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client"),
  createManagementClient: () => api,
}));

const orgID = "58600000-0000-0000-0000-000000000001";
const packageID = "58600000-0000-0000-0000-000000000002";
const t = getDictionary("ko");
const labels = {
  ...t.tokens,
  ...t.codeBlock,
  packages: "패키지",
  packageSelection: "패키지 선택",
  read: "읽기",
  publish: "읽기 및 게시",
};

afterEach(cleanup);
beforeEach(() => {
  for (const method of Object.values(api)) method.mockReset();
  api.GET.mockResolvedValue({
    data: [{ id: packageID, scope: "studio", name: "network-kit", visibility: "private" }],
    response: new Response(null, { status: 200 }),
  });
  api.POST.mockResolvedValue({
    data: {
      id: "58600000-0000-0000-0000-000000000003",
      name: "Read CI",
      token: "swr_example_not_a_real_key",
      scopes: ["package:read"],
      packages: [{ packageID, permission: "read" }],
    },
    response: new Response(null, { status: 201 }),
  });
});

describe("TokenManager explicit package access", () => {
  it("selects a package and sends only its explicit cap with the minimum scope", async () => {
    render(<TokenManager locale="ko" orgId={orgID} initial={[]} labels={labels} />);
    fireEvent.change(screen.getByRole("textbox", { name: t.tokens.nameLabel }), { target: { value: "Read CI" } });
    const checkbox = await screen.findByRole("checkbox", { name: "studio.network-kit" });
    expect(screen.getByRole("button", { name: t.tokens.create })).toBeDisabled();
    fireEvent.click(checkbox);
    fireEvent.click(screen.getByRole("button", { name: t.tokens.create }));
    await waitFor(() => expect(api.POST).toHaveBeenCalledTimes(1));
    expect(api.POST).toHaveBeenCalledWith("/api/orgs/{id}/tokens", {
      params: { path: { id: orgID } },
      body: { name: "Read CI", scopes: ["package:read"], packages: [{ packageID, permission: "read" }] },
    });
    expect(await screen.findByText("swr_example_not_a_real_key")).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole("button", { name: t.codeBlock.copy })).toHaveFocus());
  });

  it("distinguishes a package lookup failure from an empty list and retries", async () => {
    api.GET.mockResolvedValueOnce({ response: new Response(null, { status: 503 }) });
    render(<TokenManager locale="ko" orgId={orgID} initial={[]} labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.packagesFailed);
    expect(screen.queryByText(labels.noPackages)).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: labels.retry }));
    expect(await screen.findByRole("checkbox", { name: "studio.network-kit" })).toBeInTheDocument();
    expect(api.GET).toHaveBeenCalledTimes(2);
  });

  it("does not issue a token without packages and links to the selected organization's package setup", async () => {
    api.GET.mockResolvedValue({ data: [], response: new Response(null, { status: 200 }) });
    render(<TokenManager locale="ko" orgId={orgID} initial={[]} labels={labels} />);
    expect(await screen.findByText(labels.noPackages)).toBeInTheDocument();
    expect(screen.getByRole("link", { name: /패키지 추가/ })).toHaveAttribute("href", "/ko/dashboard/packages/new?org=" + orgID);
    fireEvent.change(screen.getByRole("textbox", { name: labels.nameLabel }), { target: { value: "No wildcard" } });
    expect(screen.getByRole("button", { name: labels.create })).toBeDisabled();
    expect(api.POST).not.toHaveBeenCalled();
  });

  it.each([403, 404])("hides the prior private list and form when current package access is denied (%s)", async status => {
    api.GET.mockResolvedValue({ response: new Response(null, { status }) });
    render(<TokenManager locale="ko" orgId={orgID}
      initial={[{ id: "existing", name: "Private token metadata", scopes: ["package:read"], revoked: false }]} labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.accessLost);
    expect(screen.queryByText("Private token metadata")).not.toBeInTheDocument();
    expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
    expect(screen.queryByRole("checkbox")).not.toBeInTheDocument();
    expect(api.POST).not.toHaveBeenCalled();
  });

  it("closes the one-time key without placing it in the metadata list", async () => {
    render(<TokenManager locale="ko" orgId={orgID} initial={[]} labels={labels} />);
    fireEvent.change(screen.getByRole("textbox", { name: labels.nameLabel }), { target: { value: "Read CI" } });
    fireEvent.click(await screen.findByRole("checkbox", { name: "studio.network-kit" }));
    fireEvent.click(screen.getByRole("button", { name: labels.create }));
    expect(await screen.findByText("swr_example_not_a_real_key")).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: labels.close }));
    expect(screen.queryByText("swr_example_not_a_real_key")).not.toBeInTheDocument();
    expect(screen.getByText("Read CI")).toBeInTheDocument();
    expect(api.GET).toHaveBeenCalledTimes(1);
  });

  it("ignores a late issued key after an organization remount", async () => {
    let complete!: (value: unknown) => void;
    const pending = new Promise<unknown>(resolve => { complete = resolve; });
    api.POST.mockReturnValueOnce(pending);
    const view = render(<TokenManager key={orgID} locale="ko" orgId={orgID} initial={[]} labels={labels} />);
    fireEvent.change(screen.getByRole("textbox", { name: labels.nameLabel }), { target: { value: "Old organization" } });
    fireEvent.click(await screen.findByRole("checkbox", { name: "studio.network-kit" }));
    fireEvent.click(screen.getByRole("button", { name: labels.create }));
    await waitFor(() => expect(api.POST).toHaveBeenCalledTimes(1));
    const nextOrg = "58600000-0000-0000-0000-000000000005";
    api.GET.mockResolvedValue({ data: [{ id: "58600000-0000-0000-0000-000000000006", scope: "next-org", name: "kit" }],
      response: new Response(null, { status: 200 }) });
    view.rerender(<TokenManager key={nextOrg} locale="ko" orgId={nextOrg} initial={[]} labels={labels} />);
    expect(await screen.findByRole("checkbox", { name: "next-org.kit" })).toBeInTheDocument();
    await act(async () => complete({ data: { id: "old-issued", name: "Old organization", token: "swr_late_example_key",
      scopes: ["package:read"], packages: [{ packageID, permission: "read" }] }, response: new Response(null, { status: 201 }) }));
    expect(screen.queryByText("swr_late_example_key")).not.toBeInTheDocument();
    expect(screen.queryByText("Old organization")).not.toBeInTheDocument();
    expect(screen.getByRole("textbox", { name: labels.nameLabel })).toHaveValue("");
  });
});
