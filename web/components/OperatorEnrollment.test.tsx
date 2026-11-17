import "@testing-library/jest-dom/vitest";
import { StrictMode } from "react";
import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { OperatorEnrollment } from "./OperatorEnrollment";

const mocks = vi.hoisted(() => ({ request: vi.fn(), create: vi.fn() }));
vi.mock("@/lib/api/operator", () => ({ operatorRequest: mocks.request }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyCreation: mocks.create }));
vi.mock("./Logo", () => ({ Logo: () => <span>Swift Registry</span> }));
const labels = getDictionary("ko").operatorAuth, copy = labels.enrollment;
const token = "a".repeat(43);
const options = { accountID: "abcdefab-abcd-4abc-8abc-abcdefabcdef", options: {
  challenge: "fixture", user: { id: "fixture", name: "operator@example.test", displayName: "Operator" },
  rp: { id: "admin.example.test", name: "Operators" }, pubKeyCredParams: [],
  authenticatorSelection: { userVerification: "required", residentKey: "required" },
} };
const credential = { id: "fixture-key", response: {} };

describe("operator invitation enrollment", () => {
  beforeEach(() => {
    vi.resetAllMocks(); vi.stubGlobal("isSecureContext", true); vi.stubGlobal("PublicKeyCredential", function () {});
    Object.defineProperty(navigator, "credentials", { configurable: true, value: { create: vi.fn() } });
    window.history.replaceState(null, "", `/ko/operator-invitation#token=${token}`);
    mocks.create.mockResolvedValue(credential);
  });
  afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

  it("scrubs the fragment even in Strict Mode, then verifies and registers without signing in", async () => {
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce(undefined);
    render(<StrictMode><OperatorEnrollment locale="ko" labels={labels} /></StrictMode>);
    expect(window.location.hash).toBe(""); expect(mocks.request).not.toHaveBeenCalled();
    await userEvent.click(await screen.findByRole("button", { name: copy.verify }));
    expect(await screen.findByText("operator@example.test")).toBeInTheDocument();
    const signal = mocks.request.mock.calls[0][4].signal;
    expect(mocks.request.mock.calls[0]).toEqual(["ko", "/api/operator/auth/invitation/verify", "POST", { token }, { signal }]);
    expect(screen.getByRole("button", { name: copy.register })).toBeDisabled();
    await userEvent.type(screen.getByRole("textbox", { name: copy.name }), " Operator ");
    await userEvent.click(screen.getByRole("button", { name: copy.register }));
    expect(await screen.findByRole("heading", { name: copy.completeTitle })).toBeInTheDocument();
    const registrationSignal = mocks.create.mock.calls[0][1];
    expect(mocks.create).toHaveBeenCalledWith(options.options, registrationSignal);
    expect(mocks.request.mock.calls[1]).toEqual(["ko", "/api/operator/auth/invitation/complete", "POST", {
      accountID: options.accountID, name: "Operator", credential,
    }, { signal: registrationSignal }]);
    expect(mocks.request).toHaveBeenCalledTimes(2);
    expect(screen.getByRole("link", { name: labels.back })).toHaveAttribute("href", "/ko/operator-login");
  });

  it("rejects duplicated or absent fragment tokens without making a request", async () => {
    window.history.replaceState(null, "", `/ko/operator-invitation#token=${token}&token=${token}`);
    render(<OperatorEnrollment locale="ko" labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(copy.invalid);
    expect(screen.getByRole("button", { name: copy.verify })).toBeDisabled();
    expect(mocks.request).not.toHaveBeenCalled(); expect(window.location.hash).toBe("");
  });

  it("rejects enrollment options that do not require user verification", async () => {
    mocks.request.mockResolvedValueOnce({ ...options, options: { ...options.options,
      authenticatorSelection: { userVerification: "preferred", residentKey: "required" } } });
    render(<OperatorEnrollment locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: copy.verify }));
    expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
    expect(mocks.create).not.toHaveBeenCalled(); expect(mocks.request).toHaveBeenCalledTimes(1);
  });

  it("does not submit a late credential after cancellation", async () => {
    let finish!: (value: typeof credential) => void;
    mocks.request.mockResolvedValueOnce(options);
    mocks.create.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    render(<OperatorEnrollment locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: copy.verify }));
    await userEvent.type(await screen.findByRole("textbox", { name: copy.name }), "Operator");
    await userEvent.click(screen.getByRole("button", { name: copy.register }));
    await waitFor(() => expect(mocks.create).toHaveBeenCalled());
    const signal = mocks.create.mock.calls[0][1];
    await userEvent.click(screen.getByRole("button", { name: labels.cancel }));
    expect(signal.aborted).toBe(true);
    await act(async () => finish(credential));
    expect(mocks.request).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("alert")).toHaveTextContent(labels.canceled);
    expect(screen.getByRole("button", { name: copy.verify })).toBeEnabled();
  });

  it("aborts on unmount and ignores late invitation options", async () => {
    let finish!: (value: typeof options) => void;
    mocks.request.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = render(<OperatorEnrollment locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: copy.verify }));
    const signal = mocks.request.mock.calls[0][4].signal;
    view.unmount(); expect(signal.aborted).toBe(true);
    await act(async () => finish(options));
    expect(mocks.create).not.toHaveBeenCalled(); expect(mocks.request).toHaveBeenCalledTimes(1);
  });

  it("clears the secret from the URL even on an unsupported browser", async () => {
    vi.stubGlobal("isSecureContext", false);
    render(<OperatorEnrollment locale="ko" labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.unsupported);
    expect(window.location.hash).toBe("");
    expect(screen.getByRole("button", { name: copy.verify })).toBeDisabled();
    expect(mocks.request).not.toHaveBeenCalled();
  });
});
