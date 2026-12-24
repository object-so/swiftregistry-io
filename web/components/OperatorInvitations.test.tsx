import "@testing-library/jest-dom/vitest";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useLayoutEffect } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ApiError } from "@/lib/api/client";
import ko from "@/messages/ko.json";
import { OperatorInvitations } from "./OperatorInvitations";

const mocks = vi.hoisted(() => ({ request: vi.fn(), assertion: vi.fn(), invalid: vi.fn(), busy: vi.fn() }));
vi.mock("@/lib/api/operator", () => ({ operatorRequest: mocks.request }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyAssertion: mocks.assertion }));
const labels = ko.operatorAuth, copy = labels.invitations;
const operatorID = "00000000-0000-4000-8000-000000000001", invitationID = "00000000-0000-4000-8000-000000000002";
const options = { challenge: "fixture", rpId: "admin.example.test", userVerification: "required" };
const credential = { id: "fixture-key", response: {} };
const action = { kind: "invite", email: "target@example.test", role: "support" };
function view(allowedActions?: ("grantRole" | "revokeRole")[]) {
  return render(<OperatorInvitations locale="ko" operatorID={operatorID} labels={labels} allowedActions={allowedActions}
    onInvalidIdentity={mocks.invalid} onBusyChange={mocks.busy} />);
}
async function invite() {
  await userEvent.type(screen.getByRole("textbox", { name: copy.email }), "Target@Example.test");
  await userEvent.click(screen.getByRole("button", { name: copy.submit }));
}

describe("operator invitation actions", () => {
  beforeEach(() => { vi.resetAllMocks(); mocks.assertion.mockResolvedValue(credential); });
  afterEach(() => cleanup());

  it("hides only the invitation rejected at cancellation completion", async () => {
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce({ invitationID })
      .mockResolvedValueOnce(options).mockResolvedValueOnce({ invitationID: operatorID })
      .mockResolvedValueOnce(options).mockRejectedValueOnce(new ApiError(409, undefined));
    view();
    await invite();
    await invite();
    await userEvent.click(screen.getAllByRole("button", { name: copy.revoke })[0]);
    expect(await screen.findByRole("alert")).toHaveTextContent(copy.conflict);
    expect(screen.getByText(invitationID).closest("li")!.querySelector("button")).toBeNull();
    expect(screen.getByText(operatorID).closest("li")!.querySelector("button")).toBeEnabled();
    expect(mocks.invalid).not.toHaveBeenCalled();
  });

  it("explains invalid role reasons", async () => {
    const role = labels.roleManagement;
    view(["grantRole"]);
    await userEvent.type(screen.getByLabelText(role.operatorID), invitationID);
    fireEvent.change(screen.getByLabelText(role.reason), { target: { value: "a\tb" } });
    expect(screen.getByRole("alert")).toHaveTextContent("500");
    expect(screen.getByRole("button", { name: role.grant })).toBeDisabled();
    fireEvent.change(screen.getByLabelText(role.reason), { target: { value: "" } });
    expect(screen.getByRole("alert")).toHaveTextContent("500");
    expect(screen.getByRole("button", { name: role.grant })).toBeDisabled();
  });

  it("submits the same role change for verification and completion", async () => {
    const role = labels.roleManagement;
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce({ operatorID: invitationID });
    view(["grantRole"]);
    expect(screen.queryByRole("button", { name: role.revoke })).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: role.grant })).toBeDisabled();
    await userEvent.type(screen.getByRole("textbox", { name: role.operatorID }), invitationID);
    await userEvent.type(screen.getByRole("textbox", { name: role.reason }), "Approved rotation");
    await userEvent.click(screen.getByRole("button", { name: role.grant }));
    expect(await screen.findByText(role.updated)).toBeInTheDocument();
    const intent = { kind: "grantRole", operatorID: invitationID, role: "support", reason: "Approved rotation" };
    const context = mocks.request.mock.calls[0][4];
    expect(context.expectedOperatorID).toBe(operatorID);
    expect(mocks.request.mock.calls).toEqual([
      ["ko", "/api/operator/auth/action/options", "POST", intent, context],
      ["ko", "/api/operator/auth/action", "POST", { action: intent, locale: "ko", credential }, context],
    ]);
  });

  it.each([
    ["failed", new ApiError(503, undefined), undefined],
    ["notFound", new ApiError(404, undefined), undefined],
    ["conflict", new ApiError(409, undefined), undefined],
    ["canceled", undefined, new DOMException("Passkey prompt canceled", "NotAllowedError")],
  ] as const)("reports a role change as %s without claiming success or resending it", async (result, response, prompt) => {
    const role = labels.roleManagement;
    mocks.request.mockResolvedValueOnce(options);
    if (response) mocks.request.mockRejectedValueOnce(response);
    if (prompt) mocks.assertion.mockReset().mockRejectedValueOnce(prompt);
    view(["revokeRole"]);
    await userEvent.type(screen.getByRole("textbox", { name: role.operatorID }), invitationID);
    await userEvent.type(screen.getByRole("textbox", { name: role.reason }), "Approved rotation");
    await userEvent.click(screen.getByRole("button", { name: role.revoke }));
    expect((await screen.findByRole("alert")).textContent).toBe(role[result]);
    expect(screen.queryByText(role.updated)).not.toBeInTheDocument();
    expect(mocks.request).toHaveBeenCalledTimes(response ? 2 : 1);
  });

  it("binds both writes to the displayed operator and reauthenticates cancellation separately", async () => {
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce({ invitationID }).mockResolvedValueOnce(options).mockResolvedValueOnce({ invitationID });
    view(); await invite();
    expect(await screen.findByText(copy.sent)).toBeInTheDocument();
    const context = mocks.request.mock.calls[0][4];
    expect(context.expectedOperatorID).toBe(operatorID);
    expect(mocks.request.mock.calls[0]).toEqual(["ko", "/api/operator/auth/action/options", "POST", action, context]);
    expect(mocks.request.mock.calls[1]).toEqual(["ko", "/api/operator/auth/action", "POST", { action, locale: "ko", credential }, context]);
    expect(screen.getByRole("textbox", { name: copy.email })).toHaveValue("");
    await userEvent.click(screen.getByRole("button", { name: copy.revoke }));
    expect(await screen.findByText(copy.cancelled)).toBeInTheDocument();
    const cancellation = { kind: "cancelInvitation", invitationID }, second = mocks.request.mock.calls[2][4];
    expect(second.expectedOperatorID).toBe(operatorID); expect(second.signal).not.toBe(context.signal);
    expect(mocks.request.mock.calls[2]).toEqual(["ko", "/api/operator/auth/action/options", "POST", cancellation, second]);
    expect(mocks.request.mock.calls[3]).toEqual(["ko", "/api/operator/auth/action", "POST", { action: cancellation, locale: "ko", credential }, second]);
    expect(mocks.assertion).toHaveBeenCalledTimes(2); expect(screen.queryByRole("button", { name: copy.revoke })).not.toBeInTheDocument();
  });

  it("freezes the target fields and discards a late assertion after cancellation", async () => {
    let finish!: (value: typeof credential) => void;
    mocks.request.mockResolvedValueOnce(options);
    mocks.assertion.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    view(); await invite(); await waitFor(() => expect(mocks.assertion).toHaveBeenCalled());
    expect(screen.getByRole("textbox", { name: copy.email })).toBeDisabled();
    expect(screen.getByRole("combobox", { name: copy.role })).toBeDisabled();
    const signal = mocks.request.mock.calls[0][4].signal;
    await userEvent.click(screen.getByRole("button", { name: labels.cancel })); expect(signal.aborted).toBe(true);
    await act(async () => finish(credential));
    expect(mocks.request).toHaveBeenCalledTimes(1); expect(screen.getByRole("alert")).toHaveTextContent(copy.canceled);
    expect(mocks.busy).toHaveBeenLastCalledWith(false);
  });

  it("does not offer cancellation after the write has been submitted or retry an unknown result", async () => {
    let reject!: (error: Error) => void;
    mocks.request.mockResolvedValueOnce(options).mockImplementationOnce(() => new Promise((_, fail) => { reject = fail; }));
    view(); await invite(); await waitFor(() => expect(mocks.request).toHaveBeenCalledTimes(2));
    expect(screen.queryByRole("button", { name: labels.cancel })).not.toBeInTheDocument();
    await act(async () => reject(new ApiError(503, undefined)));
    expect(screen.getByRole("alert")).toHaveTextContent(copy.failed);
    expect(screen.queryByText(copy.sent)).not.toBeInTheDocument(); expect(mocks.request).toHaveBeenCalledTimes(2);
  });

  it("invalidates the displayed identity on denial without retrying with another account", async () => {
    mocks.request.mockResolvedValueOnce(options).mockRejectedValueOnce(new ApiError(401, undefined));
    view(); await invite(); await waitFor(() => expect(mocks.invalid).toHaveBeenCalledTimes(1));
    expect(mocks.request).toHaveBeenCalledTimes(2);
    expect(mocks.request.mock.calls.every(call => call[4].expectedOperatorID === operatorID)).toBe(true);
  });

  it("aborts on unmount and does not submit a late credential", async () => {
    let finish!: (value: typeof credential) => void;
    mocks.request.mockResolvedValueOnce(options);
    mocks.assertion.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const rendered = view(); await invite(); await waitFor(() => expect(mocks.assertion).toHaveBeenCalled());
    const signal = mocks.request.mock.calls[0][4].signal;
    rendered.unmount(); expect(signal.aborted).toBe(true);
    await act(async () => finish(credential)); expect(mocks.request).toHaveBeenCalledTimes(1);
  });

  it("aborts the pending challenge in the commit that removes the invitation controls", async () => {
    let finish!: (value: typeof options) => void;
    mocks.request.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const onControlsRemoved = vi.fn();

    function PermissionView({ allowed }: { allowed: boolean }) {
      useLayoutEffect(() => {
        if (!allowed) onControlsRemoved(mocks.request.mock.calls[0][4].signal.aborted);
      }, [allowed]);
      return allowed
        ? <OperatorInvitations locale="ko" operatorID={operatorID} labels={labels}
            onInvalidIdentity={mocks.invalid} onBusyChange={mocks.busy} />
        : null;
    }

    const rendered = render(<PermissionView allowed />);
    await invite();
    await waitFor(() => expect(mocks.request).toHaveBeenCalledTimes(1));
    rendered.rerender(<PermissionView allowed={false} />);
    expect(onControlsRemoved).toHaveBeenCalledExactlyOnceWith(true);
    await act(async () => finish(options));
    expect(mocks.assertion).not.toHaveBeenCalled();
    expect(mocks.request).toHaveBeenCalledTimes(1);
  });

  it("rejects non-UV options before opening an authenticator", async () => {
    mocks.request.mockResolvedValueOnce({ ...options, userVerification: "preferred" });
    view(); await invite(); expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
    expect(mocks.assertion).not.toHaveBeenCalled(); expect(mocks.request).toHaveBeenCalledTimes(1);
  });

  it("does not report cancellation success for an unrelated invitation receipt", async () => {
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce({ invitationID }).mockResolvedValueOnce(options)
      .mockResolvedValueOnce({ invitationID: operatorID });
    view(); await invite(); await userEvent.click(await screen.findByRole("button", { name: copy.revoke }));
    expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
    expect(screen.queryByText(copy.cancelled)).not.toBeInTheDocument();
  });
});
