import { StrictMode } from "react";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { AccountRecovery, RecoveryLink } from "./AccountRecovery";

const { get, post, replace, router } = vi.hoisted(() => {
  const replace = vi.fn();
  return { get: vi.fn(), post: vi.fn(), replace, router: { replace } };
});
vi.mock("next/navigation", () => ({ useRouter: () => router }));
vi.mock("@/lib/api/client", async () => ({
  ...await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client"),
  createManagementClient: () => ({ GET: get, POST: post }),
}));
const dict = getDictionary("en"), t = dict.recovery;
const labels = { ...t, email: dict.auth.email, serverError: dict.auth.serverError };
const ok = (data: unknown, status = 200) => ({ data, response: new Response(null, { status }) });
function renderFlow(mode: "forgot" | "reset" | "verify", url: string) {
  window.history.replaceState(null, "", url);
  return render(<AccountRecovery locale="en" mode={mode} labels={labels} />);
}
function password(value = "synthetic-password-fixture") {
  fireEvent.change(screen.getByLabelText(t.newPassword), { target: { value } });
  fireEvent.change(screen.getByLabelText(t.confirmPassword), { target: { value } });
}

beforeEach(() => {
  get.mockReset(); post.mockReset(); replace.mockReset();
  window.localStorage.clear(); window.sessionStorage.clear();
  get.mockImplementation(async (path) => path === "/api/auth/capabilities"
    ? ok({ passwordReset: true, emailVerification: true }) : ok({ email: "current@example.com", verifiedAt: null }));
  post.mockImplementation(async (path) => ok(undefined, path.endsWith("/request") ? 202 : 204));
});
afterEach(cleanup);

describe("account recovery", () => {
  it.each(["forgot", "reset", "verify"] as const)("keeps %s closed when unconfigured", async (mode) => {
    get.mockResolvedValue(ok({ passwordReset: false, emailVerification: false }));
    renderFlow(mode, `/en/${mode === "forgot" ? "forgot-password" : mode === "reset" ? "reset-password" : "verify-email"}#token=synthetic-token-secret`);
    await screen.findByText(t.unavailable);
    expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
    expect(post).not.toHaveBeenCalled();
    expect(window.location.hash).toBe("");
  });

  it("clears the address before requests, retains token only in memory under StrictMode and never auto-confirms", async () => {
    const secret = "synthetic-fragment-secret";
    window.history.replaceState(null, "", `/en/reset-password?private=discard#token=${secret}`);
    get.mockImplementation(async () => {
      expect(window.location.hash).toBe(""); expect(window.location.search).toBe("");
      return ok({ passwordReset: true, emailVerification: true });
    });
    render(<StrictMode><AccountRecovery locale="en" mode="reset" labels={labels} /></StrictMode>);
    await screen.findByLabelText(t.newPassword);
    expect(post).not.toHaveBeenCalled();
    expect(document.body.textContent?.includes(secret)).toBe(false);
    password(); fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    await screen.findByText(t.resetDone);
    expect(post.mock.calls[0][0]).toBe("/api/auth/password-reset/confirm");
    expect(post.mock.calls[0][1].body.token === secret).toBe(true);
    expect(window.localStorage.length).toBe(0); expect(window.sessionStorage.length).toBe(0);
    expect(document.cookie.includes(secret)).toBe(false);
    expect(screen.queryByLabelText(t.newPassword)).not.toBeInTheDocument();
    expect(replace).not.toHaveBeenCalled();
  });

  it.each([
    { name: "query", suffix: "?token=synthetic-query-secret" },
    { name: "duplicate", suffix: "#token=one&token=two" },
    { name: "control", suffix: "#token=x%0A" },
    { name: "extra parameter", suffix: "#token=x&redirect=evil" },
  ])("rejects an invalid token source ($name)", async ({ suffix }) => {
    renderFlow("reset", "/en/reset-password" + suffix);
    await screen.findByText(t.invalidLink);
    expect(screen.queryByLabelText(t.newPassword)).not.toBeInTheDocument();
    expect(post).not.toHaveBeenCalled();
    expect(window.location.hash).toBe(""); expect(window.location.search).toBe("");
  });

  it.each(["reset", "verify"] as const)("keeps %s fragment private through an explicit capability retry", async (mode) => {
    const secret = "synthetic-capability-retry-secret";
    get.mockRejectedValueOnce(new Error("synthetic-network-failure"));
    renderFlow(mode, `/en/${mode === "reset" ? "reset-password" : "verify-email"}#token=${secret}`);
    await screen.findByText(dict.auth.serverError);
    expect(window.location.hash).toBe("");
    expect(document.body.textContent).not.toContain(secret);
    expect(post).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: dict.appError.retry }));
    if (mode === "reset") { await screen.findByLabelText(t.newPassword); password(); }
    fireEvent.click(await screen.findByRole("button", { name: mode === "reset" ? t.resetSubmit : t.verifySubmit }));
    await screen.findByText(mode === "reset" ? t.resetDone : t.verificationDone);
    expect(post.mock.calls[0][1].body.token).toBe(secret);
    expect(window.localStorage.length).toBe(0); expect(window.sessionStorage.length).toBe(0);
    expect(document.cookie).not.toContain(secret);
  });

  it("checks confirmation and clears password inputs before posting", async () => {
    renderFlow("reset", "/en/reset-password#token=synthetic-token-secret");
    await screen.findByLabelText(t.newPassword);
    password();
    fireEvent.change(screen.getByLabelText(t.confirmPassword), { target: { value: "different-password-fixture" } });
    fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    await screen.findByText(t.mismatch); expect(post).not.toHaveBeenCalled();
    password();
    post.mockImplementation(async () => {
      expect(screen.getByLabelText(t.newPassword)).toHaveValue("");
      expect(screen.getByLabelText(t.confirmPassword)).toHaveValue("");
      return ok(undefined, 204);
    });
    fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    await screen.findByText(t.resetDone);
  });

  it("accepts reset requests without reflecting user data or promising delivery", async () => {
    renderFlow("forgot", "/en/forgot-password");
    await screen.findByLabelText(dict.auth.email);
    fireEvent.change(screen.getByLabelText(dict.auth.email), { target: { value: "unknown@example.com" } });
    fireEvent.click(screen.getByRole("button", { name: t.sendReset }));
    await screen.findByText(t.accepted);
    expect(post.mock.calls[0][0]).toBe("/api/auth/password-reset/request");
    expect(document.body.textContent).not.toContain("unknown@example.com");
  });

  it("confirms a received verification token without requiring a session lookup", async () => {
    renderFlow("verify", "/en/verify-email#token=synthetic-verify-secret");
    await screen.findByRole("button", { name: t.verifySubmit });
    expect(get.mock.calls.map((x) => x[0])).not.toContain("/api/auth/email-verification");
    expect(post).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: t.verifySubmit }));
    await screen.findByText(t.verificationDone);
    expect(post.mock.calls[0][0]).toBe("/api/auth/email-verification/confirm");
    expect(Object.keys(post.mock.calls[0][1].body)).toEqual(["token"]);
  });

  it("requests verification only after authenticated status and never supplies a target email or user ID", async () => {
    renderFlow("verify", "/en/verify-email");
    await screen.findByText("current@example.com");
    fireEvent.click(screen.getByRole("button", { name: t.sendVerification }));
    await screen.findByText(t.accepted);
    expect(post.mock.calls[0]).toEqual(["/api/auth/email-verification/request", { body: {} }]);
    expect(screen.queryByText("current@example.com")).not.toBeInTheDocument();
  });

  it("shows verified status only from the current-email status API", async () => {
    get.mockImplementation(async (path) => path === "/api/auth/capabilities"
      ? ok({ passwordReset: true, emailVerification: true }) : ok({ email: "current@example.com", verifiedAt: "2026-10-16T00:00:00Z" }));
    renderFlow("verify", "/en/verify-email");
    await screen.findByText(t.verificationDone);
    expect(screen.queryByRole("button", { name: t.sendVerification })).not.toBeInTheDocument();
    expect(post).not.toHaveBeenCalled();
  });

  it("rejects an empty current email instead of offering a verification request", async () => {
    get.mockImplementation(async (path) => path === "/api/auth/capabilities"
      ? ok({ passwordReset: true, emailVerification: true }) : ok({ email: "", verifiedAt: null }));
    renderFlow("verify", "/en/verify-email");
    await screen.findByText(dict.auth.serverError);
    expect(screen.queryByRole("button", { name: t.sendVerification })).not.toBeInTheDocument();
    expect(post).not.toHaveBeenCalled();
  });

  it("redirects a missing verification session to the localized login", async () => {
    get.mockImplementation(async (path) => path === "/api/auth/capabilities"
      ? ok({ passwordReset: true, emailVerification: true }) : ok(undefined, 401));
    renderFlow("verify", "/en/verify-email");
    await waitFor(() => expect(replace).toHaveBeenCalledWith("/en/login"));
    expect(post).not.toHaveBeenCalled();
  });

  it("does not look up a session or redirect when a received fragment is malformed", async () => {
    renderFlow("verify", "/en/verify-email#token=x&token=y");
    await screen.findByText(t.invalidLink);
    expect(get.mock.calls.map((x) => x[0])).not.toContain("/api/auth/email-verification");
    expect(replace).not.toHaveBeenCalled();
  });

  it.each([422, 500, 503])("uses fixed errors for HTTP %s and never displays reflected secrets", async (status) => {
    const secret = "synthetic-reflected-secret";
    post.mockResolvedValue({ error: { detail: secret }, response: new Response(null, { status }) });
    renderFlow("reset", "/en/reset-password#token=" + secret);
    await screen.findByLabelText(t.newPassword); password();
    fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    await screen.findByText(status === 422 ? t.invalidReset : status === 503 ? t.unavailable : dict.auth.serverError);
    expect(document.body.textContent?.includes(secret)).toBe(false);
  });

  it("does not overwrite a new fragment with the completion of an older confirmation", async () => {
    let settle!: (value: ReturnType<typeof ok>) => void;
    post.mockImplementationOnce(() => new Promise((resolve) => { settle = resolve; }));
    renderFlow("reset", "/en/reset-password#token=first-secret");
    await screen.findByLabelText(t.newPassword); password();
    fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    window.history.replaceState(null, "", "/en/reset-password#token=second-secret");
    fireEvent(window, new HashChangeEvent("hashchange"));
    await act(async () => { settle(ok(undefined, 204)); });
    expect(screen.queryByText(t.resetDone)).not.toBeInTheDocument();
    password(); fireEvent.click(screen.getByRole("button", { name: t.resetSubmit }));
    await screen.findByText(t.resetDone);
    expect(post.mock.calls[1][1].body.token === "second-secret").toBe(true);
  });
});

it("recovery entry links appear only after an explicit true capability", async () => {
  get.mockResolvedValue(ok({ passwordReset: false, emailVerification: false }));
  const view = render(<RecoveryLink locale="en" kind="passwordReset">Recover</RecoveryLink>);
  await act(async () => {});
  expect(screen.queryByRole("link")).not.toBeInTheDocument();
  view.unmount();
  get.mockResolvedValue(ok({ passwordReset: true, emailVerification: false }));
  render(<RecoveryLink locale="en" kind="passwordReset">Recover</RecoveryLink>);
  expect(await screen.findByRole("link", { name: "Recover" })).toHaveAttribute("href", "/en/forgot-password");
});

it("allows an administrator-issued reset link while mail requests are disabled", async () => {
  window.location.hash = "token=administrator-reset-fixture";
  get.mockResolvedValue(ok({ passwordReset: false, emailVerification: false, passwordResetConfirmation: true }));
  render(<AccountRecovery locale="en" mode="reset" labels={labels} />);
  await waitFor(() => expect(document.querySelector('input[type="password"]')).not.toBeNull());
});
