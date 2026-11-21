import "@testing-library/jest-dom/vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ApiError } from "@/lib/api/client";
import ko from "@/messages/ko.json";
import { OperatorIdentity } from "./OperatorIdentity";

const mocks = vi.hoisted(() => ({ request: vi.fn(), replace: vi.fn(), refresh: vi.fn() }));
const router = { replace: mocks.replace, refresh: mocks.refresh };
vi.mock("@/lib/api/operator", () => ({ operatorRequest: mocks.request }));
vi.mock("next/navigation", () => ({ useRouter: () => router }));
const a = { account: { id: "00000000-0000-4000-8000-000000000001", email: "a@example.test", name: "Operator A", roles: ["support"] } };
const b = { account: { id: "00000000-0000-4000-8000-000000000002", email: "b@example.test", name: "Operator B", roles: ["auditor"] } };
const labels = ko.operatorAuth;

describe("operator identity boundary", () => {
  beforeEach(() => { mocks.request.mockReset(); vi.clearAllMocks(); });
  afterEach(() => cleanup());

  it("shows only the actual identity and assigned role", async () => {
    mocks.request.mockResolvedValueOnce(a);
    render(<OperatorIdentity locale="ko" labels={labels} />);
    expect(await screen.findByText(a.account.email)).toBeInTheDocument();
    expect(screen.getByText(labels.roles.support)).toBeInTheDocument();
    expect(mocks.request.mock.calls[0].slice(0, 4)).toEqual(["ko", "/api/operator/auth/me", "GET", undefined]);
  });
  it("replaces A on focus and binds logout to the newly displayed B", async () => {
    mocks.request.mockResolvedValueOnce(a).mockResolvedValueOnce(b).mockResolvedValueOnce(undefined);
    render(<OperatorIdentity locale="ko" labels={labels} />);
    await screen.findByText(a.account.email); fireEvent.focus(window);
    await screen.findByText(b.account.email); expect(screen.queryByText(a.account.email)).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: labels.logout }));
    await waitFor(() => expect(mocks.replace).toHaveBeenCalledWith("/ko/operator-login"));
    expect(mocks.request.mock.calls[2][4].expectedOperatorID).toBe(b.account.id);
  });
  it("discards A after a stale-session write denial without retrying as B", async () => {
    mocks.request.mockResolvedValueOnce(a).mockRejectedValueOnce(new ApiError(401, undefined));
    render(<OperatorIdentity locale="ko" labels={labels} />); await screen.findByText(a.account.email);
    await userEvent.click(screen.getByRole("button", { name: labels.logout }));
    await waitFor(() => expect(mocks.replace).toHaveBeenCalledWith("/ko/operator-login"));
    expect(screen.queryByText(a.account.email)).not.toBeInTheDocument();
    expect(mocks.request).toHaveBeenCalledTimes(2); expect(mocks.request.mock.calls[1][4].expectedOperatorID).toBe(a.account.id);
  });
  it("clears revoked identity on a focused-tab read", async () => {
    mocks.request.mockResolvedValueOnce(a).mockRejectedValueOnce(new ApiError(401, undefined));
    render(<OperatorIdentity locale="ko" labels={labels} />); await screen.findByText(a.account.email);
    fireEvent.focus(window); await waitFor(() => expect(mocks.replace).toHaveBeenCalledWith("/ko/operator-login"));
    expect(screen.queryByText(a.account.email)).not.toBeInTheDocument();
  });
  it("aborts an identity read on unmount and ignores a late result", async () => {
    let finish!: (value: typeof a) => void;
    mocks.request.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = render(<OperatorIdentity locale="ko" labels={labels} />);
    await waitFor(() => expect(mocks.request).toHaveBeenCalledTimes(1));
    const signal = mocks.request.mock.calls[0][4].signal;
    view.unmount(); expect(signal.aborted).toBe(true);
    await act(async () => finish(a)); expect(mocks.replace).not.toHaveBeenCalled();
  });
  it("offers a read retry after service failure without claiming authentication success", async () => {
    mocks.request.mockRejectedValueOnce(new ApiError(503, undefined)).mockResolvedValueOnce(a);
    render(<OperatorIdentity locale="ko" labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.identityFailed);
    await userEvent.click(screen.getByRole("button", { name: labels.refresh }));
    expect(await screen.findByText(a.account.email)).toBeInTheDocument(); expect(mocks.replace).not.toHaveBeenCalled();
  });
  it("shows invitation controls only when the server grants the action", async () => {
    const account = { ...a.account, roles: ["superadmin"] };
    mocks.request.mockResolvedValueOnce({ account }).mockResolvedValueOnce({ account, allowedActions: ["invite", "cancelInvitation"] });
    render(<OperatorIdentity locale="ko" labels={labels} />); await screen.findByText(a.account.email);
    expect(screen.queryByRole("heading", { name: labels.invitations.title })).not.toBeInTheDocument();
    expect(screen.queryByRole("link", { name: labels.policy })).not.toBeInTheDocument();
    fireEvent.focus(window);
    expect(await screen.findByRole("heading", { name: labels.invitations.title })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: labels.policy })).toHaveAttribute("href", "#operator-policy");
    expect(screen.getByRole("region", { name: labels.policy })).toHaveAttribute("id", "operator-policy");
  });
  it("unmounts invitation controls and aborts their pending challenge when the role is revoked", async () => {
    let finish!: (value: object) => void;
    mocks.request.mockResolvedValueOnce({ account: { ...a.account, roles: ["superadmin"] }, allowedActions: ["invite", "cancelInvitation"] })
      .mockImplementationOnce(() => new Promise(resolve => { finish = resolve; })).mockResolvedValueOnce(a);
    render(<OperatorIdentity locale="ko" labels={labels} />);
    await userEvent.type(await screen.findByRole("textbox", { name: labels.invitations.email }), "target@example.test");
    await userEvent.click(screen.getByRole("button", { name: labels.invitations.submit }));
    await waitFor(() => expect(mocks.request).toHaveBeenCalledTimes(2));
    const signal = mocks.request.mock.calls[1][4].signal;
    expect(screen.getByRole("button", { name: labels.logout })).toBeDisabled();
    fireEvent.focus(window);
    await waitFor(() => expect(screen.queryByRole("heading", { name: labels.invitations.title })).not.toBeInTheDocument());
    expect(signal.aborted).toBe(true);
    await act(async () => finish({ challenge: "fixture", userVerification: "required" }));
    expect(mocks.request).toHaveBeenCalledTimes(3);
    expect(screen.getByRole("button", { name: labels.logout })).toBeEnabled();
  });
});
