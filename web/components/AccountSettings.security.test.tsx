import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { accountRequest, type AccountStatus } from "@/lib/api/account";
import { AccountSettings } from "./AccountSettings";
import { ApiError } from "@/lib/api/client";

const router = vi.hoisted(() => ({ refresh: vi.fn(), replace: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => router }));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const d = getDictionary("en"), user = { id: "abcdefab-abcd-4abc-8abc-abcdefabcdef", name: "Fixture", email: "fixture@example.test" };
const status: AccountStatus = { userID: user.id, hasPassword: true, totpEnabled: false, passwordReauthenticationAllowed: true,
  ssoEnforced: false, emergencyMethodsRequired: false, passkeys: [], connections: [], ssoConnections: [], availableProviders: [] };
beforeEach(() => { vi.resetAllMocks(); history.replaceState(null, "", "/en/account"); sessionStorage.clear(); });

it("fails closed when the server snapshot belongs to a different account", () => {
  render(<AccountSettings locale="en" user={user} initial={{ ...status, userID: "00000000-0000-4000-8000-000000000099" }} labels={d.account} methodLabels={d.accountMethods} />);
  expect(screen.getByRole("alert")).toHaveTextContent(d.accountMethods.accountUnavailable); expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
  expect(accountRequest).not.toHaveBeenCalled();
});

it("clears secrets, drafts and the old account UI when a refresh returns a different actor", async () => {
  render(<AccountSettings locale="en" user={user} initial={status} labels={d.account} methodLabels={d.accountMethods} />);
  fireEvent.change(screen.getByLabelText(d.account.name), { target: { value: "Old profile draft" } });
  fireEvent.change(screen.getByLabelText(`${d.account.totp}: ${d.account.currentPassword}`), { target: { value: "old-account-secret" } });
  vi.mocked(accountRequest).mockResolvedValueOnce({ ...status, userID: "00000000-0000-4000-8000-000000000099" });
  fireEvent.click(screen.getByRole("button", { name: d.accountMethods.refresh }));
  await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(d.accountMethods.accountUnavailable));
  expect(screen.queryByDisplayValue("old-account-secret")).not.toBeInTheDocument(); expect(screen.queryByDisplayValue("Old profile draft")).not.toBeInTheDocument();
  expect(router.refresh).toHaveBeenCalled();
  const unload = new Event("beforeunload", { cancelable: true }); window.dispatchEvent(unload); expect(unload.defaultPrevented).toBe(false);
});

it("accepts UUID casing differences and disables removal of an owner's required authenticator", async () => {
  render(<AccountSettings locale="en" user={{ ...user, id: user.id.toUpperCase() }} initial={{ ...status, totpEnabled: true, ssoEnforced: true, emergencyMethodsRequired: true }} labels={d.account} methodLabels={d.accountMethods} />);
  expect(screen.queryByRole("alert")).not.toBeInTheDocument(); expect(screen.getByRole("button", { name: d.account.disable })).toBeDisabled();
  expect(screen.getByRole("button", { name: d.accountMethods.removePassword })).toBeDisabled();
});

it("keeps profile saving and authenticator setup bound to their own fields", async () => {
  render(<AccountSettings locale="en" user={user} initial={status} labels={d.account} methodLabels={d.accountMethods} />);
  vi.mocked(accountRequest).mockResolvedValueOnce({});
  fireEvent.change(screen.getByLabelText(d.account.name), { target: { value: "Updated fixture" } });
  fireEvent.click(screen.getByRole("button", { name: d.account.save }));
  await waitFor(() => expect(accountRequest).toHaveBeenCalledWith("en", "/api/account", "PATCH", { name: "Updated fixture" }, { expectedUserID: user.id }));
  await waitFor(() => expect(screen.getByRole("button", { name: d.account.setup })).toBeEnabled());
  const otpauthURI = "otpauth://totp/Fixture?secret=JBSWY3DPEHPK3PXP";
  vi.mocked(accountRequest).mockResolvedValueOnce({ otpauthURI });
  fireEvent.change(screen.getByLabelText(`${d.account.totp}: ${d.account.currentPassword}`), { target: { value: "fixture-current-password" } });
  fireEvent.click(screen.getByRole("button", { name: d.account.setup }));
  await waitFor(() => expect(screen.getByRole("link", { name: otpauthURI })).toHaveAttribute("href", otpauthURI));
  expect(accountRequest).toHaveBeenLastCalledWith("en", "/api/account/totp/setup", "POST", { currentPassword: "fixture-current-password" }, { expectedUserID: user.id });
});

it("discards the old profile and secret fields when a subject-bound write is rejected", async () => {
  render(<AccountSettings locale="en" user={user} initial={status} labels={d.account} methodLabels={d.accountMethods} />);
  vi.mocked(accountRequest).mockRejectedValueOnce(new ApiError(401, undefined));
  fireEvent.change(screen.getByLabelText(d.account.name), { target: { value: "Old account draft" } });
  fireEvent.change(screen.getByLabelText(`${d.account.totp}: ${d.account.currentPassword}`), { target: { value: "old-account-secret" } });
  fireEvent.click(screen.getByRole("button", { name: d.account.save }));
  await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(d.accountMethods.accountUnavailable));
  expect(accountRequest).toHaveBeenCalledWith("en", "/api/account", "PATCH", { name: "Old account draft" }, { expectedUserID: user.id });
  expect(screen.queryByDisplayValue("Old account draft")).not.toBeInTheDocument();
  expect(screen.queryByDisplayValue("old-account-secret")).not.toBeInTheDocument();
  expect(router.refresh).toHaveBeenCalled();
});
