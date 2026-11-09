import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { AuthForm } from "./AuthForm";

const mocks = vi.hoisted(() => ({ post: vi.fn(), account: vi.fn(), passkey: vi.fn(), push: vi.fn(), refresh: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: mocks.account }));
vi.mock("@/lib/api/client", async () => ({ ...await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client"), createManagementClient: () => ({ POST: mocks.post }) }));
vi.mock("@/lib/auth/passkeys", async () => ({ ...await vi.importActual<typeof import("@/lib/auth/passkeys")>("@/lib/auth/passkeys"), loginWithPasskey: mocks.passkey }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: mocks.push, refresh: mocks.refresh }) }));

const labels = { title: "로그인", email: "이메일", password: "비밀번호", submit: "로그인", alt: "가입", altHref: "signup", error: "자격 증명 오류", serverError: "서버 오류", passkey: "패스키", totpCode: "인증 코드",
  migration: { title: "사용자 콘솔 주소 변경", body: "새 콘솔에서 다시 로그인한 뒤 패스키를 등록해 주세요.", deadline: "기존 주소 복구 기한(UTC)", continue: "새 콘솔에서 로그인" } };
const recovery = { until: "2030-01-01T00:00:00Z", loginURL: "https://console.fixture.invalid/ko/login" };

describe("legacy login migration", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://console.fixture.invalid");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "https://app.fixture.invalid");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL", recovery.until);
    mocks.post.mockResolvedValue({ data: {}, response: new Response(null, { status: 200 }) });
    mocks.account.mockResolvedValue({}); mocks.passkey.mockResolvedValue(undefined);
  });
  afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); });

  it("shows a dated recovery notice only for the server-selected legacy login", () => {
    const { rerender } = render(<AuthForm locale="ko" mode="login" labels={labels} {...{ legacyRecovery: recovery }} />);
    expect(screen.getByRole("heading", { name: labels.migration.title })).toBeInTheDocument();
    expect(screen.getByText("2030-01-01 00:00 UTC")).toHaveAttribute("datetime", recovery.until);
    expect(screen.getByRole("link", { name: labels.migration.continue })).toHaveAttribute("href", recovery.loginURL);
    rerender(<AuthForm locale="ko" mode="login" labels={labels} />);
    expect(screen.queryByRole("heading", { name: labels.migration.title })).not.toBeInTheDocument();
  });

  it.each(["password", "totp", "passkey"])("requires a fresh primary login after legacy %s authentication and preserves only the invitation", async method => {
    const assign = vi.fn();
    vi.stubGlobal("location", Object.assign(new URL("https://app.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invite"), { assign }));
    if (method === "totp") mocks.post.mockResolvedValue({ data: { requiresTOTP: true }, response: new Response(null, { status: 202 }) });
    render(<AuthForm locale="ko" mode="login" labels={labels} />);
    if (method === "passkey") fireEvent.click(screen.getByRole("button", { name: labels.passkey }));
    else {
      fireEvent.change(screen.getByLabelText(labels.email), { target: { value: "dummy@example.invalid" } });
      fireEvent.change(screen.getByLabelText(labels.password), { target: { value: "fixture-password" } });
      fireEvent.click(screen.getByRole("button", { name: labels.submit }));
      if (method === "totp") {
        await screen.findByLabelText(labels.totpCode);
        expect(assign).not.toHaveBeenCalled();
        fireEvent.change(screen.getByLabelText(labels.totpCode), { target: { value: "123456" } });
        fireEvent.click(screen.getByRole("button", { name: labels.submit }));
      }
    }
    await waitFor(() => expect(assign).toHaveBeenCalledWith("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invite"));
    expect(mocks.push).not.toHaveBeenCalled(); expect(mocks.refresh).not.toHaveBeenCalled();
  });
});
