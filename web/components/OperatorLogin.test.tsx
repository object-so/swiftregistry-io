import "@testing-library/jest-dom/vitest";
import { act, cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { ApiError } from "@/lib/api/client";
import { OperatorLogin, type OperatorLoginLabels } from "./OperatorLogin";

const mocks = vi.hoisted(() => ({ request: vi.fn(), assertion: vi.fn(), replace: vi.fn(), refresh: vi.fn() }));
vi.mock("@/lib/api/operator", () => ({ operatorRequest: mocks.request }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyAssertion: mocks.assertion }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ replace: mocks.replace, refresh: mocks.refresh }) }));
vi.mock("./Logo", () => ({ Logo: () => <span>Swift Registry</span> }));

const labels: OperatorLoginLabels = {
  eyebrow: "운영자 콘솔", title: "운영자 로그인", body: "생체인증 또는 PIN은 기기에서 확인합니다.", submit: "패스키로 로그인",
  pending: "패스키 확인 중", cancel: "취소", recovery: "패스키를 쓸 수 없나요?", invitation: "최고 운영자의 초대로만 계정을 만듭니다.",
  unsupported: "지원되는 브라우저에서 패스키를 사용하세요.", canceled: "확인이 취소되었습니다.", denied: "로그인할 수 없습니다.", failed: "로그인을 완료하지 못했습니다.",
};
const options = { challenge: "fixture", rpId: "admin.example.test", timeout: 300000, userVerification: "required" };
const credential = { id: "fixture-key", response: {} };
const me = { account: { id: "abcdefab-abcd-4abc-8abc-abcdefabcdef", email: "operator@example.test", name: "Operator", roles: ["support"] } };

describe("operator passkey login", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.stubGlobal("isSecureContext", true);
    vi.stubGlobal("PublicKeyCredential", function () {});
    Object.defineProperty(navigator, "credentials", { configurable: true, value: { get: vi.fn() } });
    mocks.assertion.mockResolvedValue(credential);
  });
  afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

  it("uses only operator endpoints and the same abortable passkey ceremony", async () => {
    mocks.request.mockResolvedValueOnce(options).mockResolvedValueOnce(me);
    render(<OperatorLogin locale="ko" labels={labels} />);
    expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    await waitFor(() => expect(mocks.replace).toHaveBeenCalledWith("/ko/operator"));
    const signal = mocks.request.mock.calls[0][4].signal;
    expect(mocks.request.mock.calls[0].slice(0, 4)).toEqual(["ko", "/api/operator/auth/passkey/options", "POST", {}]);
    expect(mocks.assertion).toHaveBeenCalledWith(options, signal);
    expect(mocks.request.mock.calls[1]).toEqual(["ko", "/api/operator/auth/passkey", "POST", { credential }, { signal }]);
    expect(mocks.refresh).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("link", { name: labels.recovery })).toHaveAttribute("href", "/ko/operator-recovery");
  });

  it("does not submit a late assertion after the user cancels", async () => {
    let finish!: (value: typeof credential) => void;
    mocks.request.mockResolvedValueOnce(options);
    mocks.assertion.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    render(<OperatorLogin locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    await waitFor(() => expect(mocks.assertion).toHaveBeenCalled());
    const signal = mocks.assertion.mock.calls[0][1];
    await userEvent.click(screen.getByRole("button", { name: labels.cancel }));
    expect(signal.aborted).toBe(true);
    await act(async () => finish(credential));
    expect(mocks.request).toHaveBeenCalledTimes(1); expect(mocks.replace).not.toHaveBeenCalled();
    expect(screen.getByRole("alert")).toHaveTextContent(labels.canceled);
  });

  it("aborts pending options on unmount and ignores the late result", async () => {
    let finish!: (value: typeof options) => void;
    mocks.request.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = render(<OperatorLogin locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    const signal = mocks.request.mock.calls[0][4].signal;
    view.unmount(); expect(signal.aborted).toBe(true);
    await act(async () => finish(options));
    expect(mocks.assertion).not.toHaveBeenCalled(); expect(mocks.replace).not.toHaveBeenCalled();
  });

  it("shows an authentication denial without retrying or navigating", async () => {
    mocks.request.mockResolvedValueOnce(options).mockRejectedValueOnce(new ApiError(401, undefined));
    render(<OperatorLogin locale="en" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.denied);
    expect(mocks.request).toHaveBeenCalledTimes(2); expect(mocks.replace).not.toHaveBeenCalled();
  });

  it("keeps unsupported environments out of the passkey API", async () => {
    vi.stubGlobal("PublicKeyCredential", undefined);
    render(<OperatorLogin locale="ko" labels={labels} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.unsupported);
    expect(screen.getByRole("button", { name: labels.submit })).toBeDisabled();
    expect(mocks.request).not.toHaveBeenCalled();
  });

  it("rejects options that do not require user verification before touching the authenticator", async () => {
    mocks.request.mockResolvedValueOnce({ ...options, userVerification: "preferred" });
    render(<OperatorLogin locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.failed);
    expect(mocks.assertion).not.toHaveBeenCalled(); expect(mocks.replace).not.toHaveBeenCalled();
  });

  it("discards a pending ceremony when locale changes", async () => {
    let finish!: (value: typeof options) => void;
    mocks.request.mockImplementationOnce(() => new Promise(resolve => { finish = resolve; }));
    const view = render(<OperatorLogin locale="ko" labels={labels} />);
    await userEvent.click(await screen.findByRole("button", { name: labels.submit }));
    const signal = mocks.request.mock.calls[0][4].signal;
    view.rerender(<OperatorLogin locale="ja" labels={labels} />);
    expect(signal.aborted).toBe(true);
    await act(async () => finish(options));
    expect(mocks.assertion).not.toHaveBeenCalled(); expect(mocks.replace).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: labels.submit })).toBeEnabled();
  });
});
