import { StrictMode, useState } from "react";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";
import { accountRequest, type AccountStatus } from "@/lib/api/account";
import { proveAccountWithPassword, readAccountProof, finishAccountSocialMFA, changeAccountPassword, removeAccountPasskey,
  type AccountIntent } from "@/lib/auth/account-proofs";
import { proveAccountWithPasskey } from "@/lib/auth/account-passkeys";
import { saveAccountIntent } from "@/lib/auth/account-pending";
import { AccountMethods } from "./AccountMethods";

vi.mock("@/lib/auth/account-proofs", () => ({ proveAccountWithPassword: vi.fn(), readAccountProof: vi.fn(), finishAccountSocialMFA: vi.fn(),
  changeAccountPassword: vi.fn(), removeAccountPasskey: vi.fn(), startAccountConnection: vi.fn(), startAccountSocialVerification: vi.fn(), startAccountSSOVerification: vi.fn() }));
vi.mock("@/lib/auth/account-passkeys", () => ({ proveAccountWithPasskey: vi.fn(), registerAccountPasskey: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const dictionary = getDictionary("en"), t = dictionary.accountMethods, c = dictionary.account;
const uid = "abcdefab-abcd-4abc-8abc-abcdefabcdef", first = "00000000-0000-4000-8000-000000000001", second = "00000000-0000-4000-8000-000000000002";
const status: AccountStatus = { userID: uid, hasPassword: true, totpEnabled: false, passwordReauthenticationAllowed: true,
  ssoEnforced: false, emergencyMethodsRequired: false, availableProviders: [], connections: [], ssoConnections: [], passkeys: [] };
const expiry = () => new Date(Date.now() + 120_000).toISOString();
const ready = (intent: AccountIntent) => ({ intentID: intent.id, expiresAt: expiry() });
function mount(initial = status, locale: "en" | "ja" | "ko" = "en") {
  const refresh = vi.fn<() => Promise<AccountStatus>>().mockResolvedValue(initial);
  function Harness() {
    const [current, setCurrent] = useState(initial);
    async function load() { const next = await refresh(); setCurrent(next); return next; }
    const labels = getDictionary(locale);
    return <AccountMethods locale={locale} status={current} labels={labels.accountMethods} common={labels.account} onRefresh={load} />;
  }
  return { ...render(<StrictMode><Harness /></StrictMode>), refresh };
}
async function startPassword() {
  const button = screen.getByRole("button", { name: c.changePassword });
  await waitFor(() => expect(button).not.toBeDisabled()); fireEvent.click(button);
  fireEvent.click(screen.getByRole("button", { name: t.verifyPassword }));
  fireEvent.change(screen.getByLabelText(c.currentPassword), { target: { value: "fixture-current-password" } });
  fireEvent.click(screen.getByRole("button", { name: t.verify }));
  await screen.findByLabelText(c.newPassword);
}

describe("account credential action flow", () => {
  beforeEach(() => {
    vi.resetAllMocks(); sessionStorage.clear(); history.replaceState(null, "", "/en/account");
    vi.mocked(proveAccountWithPassword).mockImplementation(async (_locale, _userID, body) => ready(body.intent));
    vi.mocked(proveAccountWithPasskey).mockImplementation(async (_locale, _userID, intent) => ready(intent));
    vi.mocked(readAccountProof).mockImplementation(async (_locale, _userID, intent) => ready(intent));
    vi.mocked(changeAccountPassword).mockResolvedValue(undefined); vi.mocked(removeAccountPasskey).mockResolvedValue(undefined);
  });

  it("requires a separate confirmation after verification and sends no password-only fallback", async () => {
    const view = mount(); await startPassword(); expect(changeAccountPassword).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(c.newPassword), { target: { value: "fixture-new-password" } });
    fireEvent.click(within(screen.getByRole("dialog")).getByRole("button", { name: c.changePassword }));
    await waitFor(() => expect(view.refresh).toHaveBeenCalledOnce());
    const intent = vi.mocked(proveAccountWithPassword).mock.calls[0][2].intent;
    expect(changeAccountPassword).toHaveBeenCalledWith("en", uid, { intentID: intent.id, new: "fixture-new-password" }, expect.any(AbortSignal));
    await waitFor(() => expect(screen.queryByLabelText(c.newPassword)).not.toBeInTheDocument());
    expect(screen.getByRole("status")).toHaveTextContent(c.passwordSaved);
  });

  it("preserves a later password draft and requires fresh verification instead of resubmitting it", async () => {
    let finish!: () => void; vi.mocked(changeAccountPassword).mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    mount(); await startPassword();
    fireEvent.change(screen.getByLabelText(c.newPassword), { target: { value: "first-new-password" } });
    fireEvent.click(within(screen.getByRole("dialog")).getByRole("button", { name: c.changePassword }));
    fireEvent.change(screen.getByLabelText(c.newPassword), { target: { value: "later-new-password" } });
    await act(async () => finish());
    expect(screen.getByLabelText(c.newPassword)).toHaveValue("later-new-password");
    expect(within(screen.getByRole("dialog")).getByRole("button", { name: c.changePassword })).toBeDisabled();
    expect(screen.getByRole("button", { name: t.verifyAgain })).toBeInTheDocument(); expect(changeAccountPassword).toHaveBeenCalledOnce();
  });

  it("disables removal of the last usable passkey but removes an exact ID when names are duplicated", async () => {
    const key = { id: first, name: "Same name", createdAt: new Date().toISOString(), reauthenticationAllowed: true };
    const one = mount({ ...status, hasPassword: false, passwordReauthenticationAllowed: false, passkeys: [key] });
    await waitFor(() => expect(screen.getByRole("button", { name: t.addPasskey })).not.toBeDisabled());
    expect(screen.getByRole("button", { name: c.remove })).toBeDisabled(); one.unmount();
    const twoStatus = { ...status, hasPassword: false, passwordReauthenticationAllowed: false, passkeys: [key, { ...key, id: second }] };
    const two = mount(twoStatus); two.refresh.mockResolvedValue({ ...twoStatus, passkeys: [{ ...key, id: second }] });
    await waitFor(() => expect(screen.getAllByRole("button", { name: c.remove })[0]).not.toBeDisabled());
    fireEvent.click(screen.getAllByRole("button", { name: c.remove })[0]);
    fireEvent.click(screen.getByRole("button", { name: t.verifyOtherPasskey }));
    await screen.findByRole("button", { name: t.confirmRemove }); expect(removeAccountPasskey).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: t.confirmRemove }));
    await waitFor(() => expect(removeAccountPasskey).toHaveBeenCalledWith("en", uid, expect.objectContaining({ kind: "removePasskey", target: first }), expect.any(AbortSignal)));
    await waitFor(() => expect(screen.getAllByText("Same name")).toHaveLength(1));
  });

  it("resumes a valid uppercase server callback into confirmation without executing the action", async () => {
    const intent = { id: "1234abcd-1234-4abc-8abc-1234abcdef12", kind: "setPassword", locale: "en" } as const;
    saveAccountIntent(sessionStorage, intent, uid, location.origin, expiry());
    history.replaceState(null, "", `/en/account?org=${second}&reauth=ready&intent=${intent.id.toUpperCase()}`);
    mount(); await screen.findByLabelText(c.newPassword);
    expect(readAccountProof).toHaveBeenCalledWith("en", uid, expect.objectContaining({ id: intent.id, kind: "setPassword" }), expect.any(AbortSignal));
    expect(changeAccountPassword).not.toHaveBeenCalled(); expect(location.search).toBe(`?org=${second}`);
  });

  it.each(["account", "intent", "expiry"])("rejects a callback with mismatched %s metadata", async mismatch => {
    const intent = { id: first, kind: "setPassword", locale: "en" } as const;
    saveAccountIntent(sessionStorage, intent, mismatch === "account" ? second : uid, location.origin, expiry());
    if (mismatch === "expiry") {
      const key = "swr-account-intent", saved = JSON.parse(sessionStorage.getItem(key)!); saved.expiresAt = Date.now() - 1; sessionStorage.setItem(key, JSON.stringify(saved));
    }
    history.replaceState(null, "", `/en/account?reauth=ready&intent=${mismatch === "intent" ? second : first}`);
    mount(); await screen.findByRole("alert"); expect(readAccountProof).not.toHaveBeenCalled(); expect(changeAccountPassword).not.toHaveBeenCalled();
    expect(screen.queryByLabelText(c.newPassword)).not.toBeInTheDocument();
  });

  it("keeps an MFA callback separate from confirmation and preserves text recovery codes", async () => {
    const intent = { id: first, kind: "setPassword", locale: "en" } as const;
    saveAccountIntent(sessionStorage, intent, uid, location.origin, expiry()); history.replaceState(null, "", `/en/account?reauth=mfa&intent=${first}`);
    vi.mocked(finishAccountSocialMFA).mockResolvedValue(ready(intent)); mount({ ...status, totpEnabled: true });
    await screen.findByLabelText(c.code); expect(screen.queryByLabelText(c.newPassword)).not.toBeInTheDocument();
    fireEvent.click(screen.getByLabelText(t.useRecoveryCode)); fireEvent.change(screen.getByLabelText(t.recoveryCode), { target: { value: "alpha-beta-fixture" } });
    fireEvent.click(screen.getByRole("button", { name: t.verify })); await screen.findByLabelText(c.newPassword);
    expect(finishAccountSocialMFA).toHaveBeenCalledWith("en", uid, { intentID: first, recoveryCode: "alpha-beta-fixture" }, expect.any(AbortSignal));
    expect(changeAccountPassword).not.toHaveBeenCalled();
  });

  it("preserves the visible list after a denied removal and requires verification again", async () => {
    const key = { id: first, name: "Work key", createdAt: new Date().toISOString(), reauthenticationAllowed: true };
    vi.mocked(removeAccountPasskey).mockRejectedValueOnce(new ApiError(409, undefined)); mount({ ...status, passkeys: [key] });
    await waitFor(() => expect(screen.getByRole("button", { name: c.remove })).not.toBeDisabled()); fireEvent.click(screen.getByRole("button", { name: c.remove }));
    fireEvent.click(screen.getByRole("button", { name: t.verifyPassword })); fireEvent.change(screen.getByLabelText(c.currentPassword), { target: { value: "fixture-current-password" } });
    fireEvent.click(screen.getByRole("button", { name: t.verify })); await screen.findByRole("button", { name: t.confirmRemove });
    fireEvent.click(screen.getByRole("button", { name: t.confirmRemove })); await screen.findByRole("alert");
    expect(screen.getByRole("alert")).toHaveTextContent(t.lastMethod);
    expect(screen.getByText("Work key")).toBeInTheDocument(); expect(screen.getByRole("button", { name: t.confirmRemove })).toBeDisabled();
  });

  it.each((["en", "ja", "ko"] as const).flatMap(locale => [
    { locale, problem: "reauthentication-required", message: "proofRequired" },
    { locale, problem: "emergency-sign-in-required", message: "ownerPolicy" },
    { locale, problem: "unrecognized", message: "error" },
  ] as const))("shows the $locale action guidance for $problem without allowing a second removal", async ({ locale, problem, message }) => {
    const { account: common, accountMethods: methods } = getDictionary(locale);
    const key = { id: first, name: "Work key", createdAt: new Date().toISOString(), reauthenticationAllowed: true };
    vi.mocked(removeAccountPasskey).mockRejectedValueOnce(new ApiError(403, {
      type: "https://swiftregistry.io/problems/" + problem,
      status: 403,
      detail: "synthetic backend diagnostic",
    }));
    const view = mount({ ...status, passkeys: [key] }, locale);
    const remove = screen.getByRole("button", { name: common.remove });
    await waitFor(() => expect(remove).toBeEnabled());
    fireEvent.click(remove);
    fireEvent.click(screen.getByRole("button", { name: methods.verifyPassword }));
    fireEvent.change(screen.getByLabelText(common.currentPassword), { target: { value: "fixture-current-password" } });
    fireEvent.click(screen.getByRole("button", { name: methods.verify }));
    const confirm = await screen.findByRole("button", { name: methods.confirmRemove });
    fireEvent.click(confirm);

    const notice = await screen.findByRole("alert");
    expect(notice).toHaveTextContent(methods[message]);
    expect(notice).not.toHaveTextContent("synthetic backend diagnostic");
    expect(notice).toHaveFocus();
    expect(screen.getByText("Work key")).toBeInTheDocument();
    expect(confirm).toBeDisabled();
    fireEvent.click(screen.getByRole("button", { name: methods.verifyAgain }));
    expect(await screen.findByRole("button", { name: methods.verifyPassword })).toBeEnabled();
    expect(removeAccountPasskey).toHaveBeenCalledTimes(1);
    expect(view.refresh).not.toHaveBeenCalled();
  });

  it("offers a real recovery entry without enabling credential changes when no source is usable", async () => {
    mount({ ...status, hasPassword: false, passwordReauthenticationAllowed: false,
      connections: [{ id: first, provider: "google", reauthenticationAllowed: false }] });
    await waitFor(() => expect(screen.getByRole("link", { name: c.login })).toHaveAttribute("href", "/en/login"));
    expect(screen.getByRole("button", { name: t.setPassword })).toBeDisabled();
    expect(screen.getByRole("button", { name: t.addPasskey })).toBeDisabled();
    expect(screen.getByRole("button", { name: t.disconnect })).toBeDisabled();
  });

  it.each([
    ["github", "GitHub", "https://github.com/settings/applications"],
    ["google", "Google", "https://support.google.com/accounts/answer/13533235"],
  ] as const)("offers separate %s access management after confirming the local unlink", async (provider, name, url) => {
    const linked: AccountStatus = { ...status, availableProviders: [provider], connections: [{ id: first, provider, reauthenticationAllowed: true }] };
    const view = mount(linked);
    view.refresh.mockResolvedValueOnce({ ...status, availableProviders: [provider] });
    const disconnect = screen.getByRole("button", { name: t.disconnect });
    await waitFor(() => expect(disconnect).toBeEnabled());
    fireEvent.click(disconnect);
    fireEvent.click(screen.getByRole("button", { name: t.verifyPassword }));
    fireEvent.change(screen.getByLabelText(c.currentPassword), { target: { value: "fixture-password" } });
    fireEvent.click(screen.getByRole("button", { name: t.verify }));
    const confirm = await screen.findByRole("button", { name: t.confirmRemove });
    expect(screen.queryByRole("link", { name: t.manageProviderAccess.replace("{provider}", name) })).not.toBeInTheDocument();
    fireEvent.click(confirm);

    const notice = await screen.findByRole("status");
    expect(notice).toHaveTextContent(t.connectionRemoved);
    expect(within(notice).getByRole("link", { name: t.manageProviderAccess.replace("{provider}", name) })).toHaveAttribute("href", url);
    expect(accountRequest).toHaveBeenCalledWith("en", `/api/account/connections/${first}`, "DELETE", expect.any(Object), expect.any(Object));
    expect(accountRequest).toHaveBeenCalledTimes(1);
  });

  it("does not relabel or submit an unlink target removed by another session", async () => {
    const linked: AccountStatus = { ...status, availableProviders: ["github"], connections: [{ id: first, provider: "github", reauthenticationAllowed: true }] };
    const refresh = vi.fn<() => Promise<AccountStatus>>().mockResolvedValue(status);
    const view = render(<AccountMethods locale="en" status={linked} labels={t} common={c} onRefresh={refresh} />);
    await waitFor(() => expect(screen.getByRole("button", { name: t.disconnect })).not.toBeDisabled()); fireEvent.click(screen.getByRole("button", { name: t.disconnect }));
    fireEvent.click(screen.getByRole("button", { name: t.verifyPassword })); fireEvent.change(screen.getByLabelText(c.currentPassword), { target: { value: "fixture-password" } });
    fireEvent.click(screen.getByRole("button", { name: t.verify })); await screen.findByRole("button", { name: t.confirmRemove });
    view.rerender(<AccountMethods locale="en" status={status} labels={t} common={c} onRefresh={refresh} />);
    expect(screen.getByRole("dialog", { name: t.disconnect })).toBeInTheDocument(); expect(screen.getByRole("alert")).toHaveTextContent(t.targetChanged);
    expect(screen.getByRole("button", { name: t.confirmRemove })).toBeDisabled(); fireEvent.click(screen.getByRole("button", { name: t.confirmRemove }));
    expect(accountRequest).not.toHaveBeenCalled();
  });
});
