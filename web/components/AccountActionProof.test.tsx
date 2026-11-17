import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { AccountActionProof, type AccountProofLabels, type AccountProofSource } from "./AccountActionProof";
import { proveAccountWithPassword, type AccountProofReady } from "@/lib/auth/account-proofs";
import { proveAccountWithPasskey } from "@/lib/auth/account-passkeys";
import { ApiError } from "@/lib/api/client";

vi.mock("@/lib/auth/account-proofs", () => ({ proveAccountWithPassword: vi.fn(), startAccountSocialVerification: vi.fn(), startAccountSSOVerification: vi.fn() }));
vi.mock("@/lib/auth/account-passkeys", () => ({ proveAccountWithPasskey: vi.fn() }));
const labels: AccountProofLabels = {
  verifyRegistered: "Verify with a registered method.", verifyKept: "Verify with a method you will keep.",
  currentPassword: "Current password", code: "Authenticator code", recoveryCode: "Recovery code", useRecoveryCode: "Use recovery code",
  verify: "Verify", verifying: "Verifying…", cancel: "Cancel", error: "Verification failed.", sessionExpired: "Session expired.", noVerification: "No usable verification method.",
};
const intent = { id: "00000000-0000-4000-8000-000000000002", kind: "removePasskey", target: "00000000-0000-4000-8000-000000000003", locale: "en" } as const;
const userID = "00000000-0000-4000-8000-000000000001";
const passwordSource: AccountProofSource = { kind: "password", label: "Password", requiresTOTP: true, allowRecovery: false };
const ready = (): AccountProofReady => ({ intentID: intent.id, expiresAt: new Date(Date.now() + 60_000).toISOString() });
function mount(sources: AccountProofSource[] = [passwordSource]) {
  const onVerified = vi.fn(), onCancel = vi.fn();
  const view = render(<AccountActionProof locale="en" userID={userID} intent={intent} sources={sources} title="Remove work passkey"
    labels={labels} onVerified={onVerified} onCancel={onCancel} />);
  return { ...view, onVerified, onCancel };
}

describe("account action verification panel", () => {
  beforeEach(() => { vi.resetAllMocks(); sessionStorage.clear(); });

  it("verifies the exact removal intent with password and TOTP without executing a removal", async () => {
    const result = ready(); vi.mocked(proveAccountWithPassword).mockResolvedValueOnce(result);
    const view = mount(); expect(screen.getByRole("dialog")).toHaveFocus();
    expect(screen.getByText(labels.verifyKept)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Password" }));
    expect(screen.getByLabelText(labels.currentPassword)).toHaveFocus();
    expect(screen.queryByLabelText(labels.useRecoveryCode)).not.toBeInTheDocument();
    fireEvent.change(screen.getByLabelText(labels.currentPassword), { target: { value: "fixture-password" } });
    fireEvent.change(screen.getByLabelText(labels.code), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: labels.verify }));
    await waitFor(() => expect(view.onVerified).toHaveBeenCalledWith(result));
    expect(proveAccountWithPassword).toHaveBeenCalledWith("en", userID, { intent, currentPassword: "fixture-password", code: "123456" }, expect.any(AbortSignal));
    expect(screen.getByLabelText(labels.currentPassword)).toHaveValue("");
    expect(screen.getByLabelText(labels.code)).toHaveValue("");
  });

  it("keeps recovery codes as text only when this password source permits them", async () => {
    vi.mocked(proveAccountWithPassword).mockResolvedValueOnce(ready()); mount([{ ...passwordSource, allowRecovery: true }]);
    fireEvent.click(screen.getByRole("button", { name: "Password" }));
    fireEvent.change(screen.getByLabelText(labels.currentPassword), { target: { value: "fixture-password" } });
    fireEvent.click(screen.getByLabelText(labels.useRecoveryCode));
    fireEvent.change(screen.getByLabelText(labels.recoveryCode), { target: { value: "alpha-beta-123" } });
    fireEvent.click(screen.getByRole("button", { name: labels.verify }));
    await waitFor(() => expect(proveAccountWithPassword).toHaveBeenCalledWith("en", userID, { intent, currentPassword: "fixture-password", recoveryCode: "alpha-beta-123" }, expect.any(AbortSignal)));
  });

  it("clears password and authenticator input when the captured account context is no longer authorized", async () => {
    vi.mocked(proveAccountWithPassword).mockRejectedValueOnce(new ApiError(401, undefined));
    const view = mount(); fireEvent.click(screen.getByRole("button", { name: "Password" }));
    fireEvent.change(screen.getByLabelText(labels.currentPassword), { target: { value: "old-account-password" } });
    fireEvent.change(screen.getByLabelText(labels.code), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: labels.verify }));
    await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(labels.sessionExpired));
    expect(screen.getByLabelText(labels.currentPassword)).toHaveValue("");
    expect(screen.getByLabelText(labels.code)).toHaveValue("");
    expect(view.onVerified).not.toHaveBeenCalled();
  });

  it("cancels an authenticator request and ignores a late response", async () => {
    let finish!: (value: AccountProofReady) => void;
    vi.mocked(proveAccountWithPasskey).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = mount([{ kind: "passkey", label: "Another passkey" }]);
    fireEvent.click(screen.getByRole("button", { name: "Another passkey" }));
    const signal = vi.mocked(proveAccountWithPasskey).mock.calls[0][3]!;
    fireEvent.click(screen.getByRole("button", { name: labels.cancel }));
    expect(signal.aborted).toBe(true); expect(view.onCancel).toHaveBeenCalledOnce();
    await act(async () => finish(ready())); expect(view.onVerified).not.toHaveBeenCalled();
  });

  it("does not advance after an expired proof and offers cancellation when no method is usable", async () => {
    vi.mocked(proveAccountWithPasskey).mockResolvedValueOnce({ ...ready(), expiresAt: new Date(Date.now() - 1).toISOString() });
    const view = mount([{ kind: "passkey", label: "Passkey" }]); fireEvent.click(screen.getByRole("button", { name: "Passkey" }));
    await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(labels.error)); expect(view.onVerified).not.toHaveBeenCalled();
    view.unmount(); const empty = mount([]); expect(screen.getByRole("status")).toHaveTextContent(labels.noVerification);
    fireEvent.keyDown(screen.getByRole("dialog"), { key: "Escape" }); expect(empty.onCancel).toHaveBeenCalledOnce();
  });

  it.each(["account", "intent"])("clears secrets and rejects the old result when the %s changes during verification", async changed => {
    let finish!: (value: AccountProofReady) => void;
    vi.mocked(proveAccountWithPassword).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = mount(); fireEvent.click(screen.getByRole("button", { name: "Password" }));
    fireEvent.change(screen.getByLabelText(labels.currentPassword), { target: { value: "previous-account-password" } });
    fireEvent.change(screen.getByLabelText(labels.code), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: labels.verify }));
    const signal = vi.mocked(proveAccountWithPassword).mock.calls[0][3]!;
    view.rerender(<AccountActionProof locale="en" userID={changed === "account" ? "00000000-0000-4000-8000-000000000099" : userID}
      intent={changed === "intent" ? { ...intent, id: "00000000-0000-4000-8000-000000000099" } : intent}
      sources={[passwordSource]} title="Remove work passkey" labels={labels} onVerified={view.onVerified} onCancel={view.onCancel} />);
    expect(signal.aborted).toBe(true); expect(screen.queryByLabelText(labels.currentPassword)).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: "Password" }));
    expect(screen.getByLabelText(labels.currentPassword)).toHaveValue(""); expect(screen.getByLabelText(labels.code)).toHaveValue("");
    await act(async () => finish(ready())); expect(view.onVerified).not.toHaveBeenCalled();
  });
});
