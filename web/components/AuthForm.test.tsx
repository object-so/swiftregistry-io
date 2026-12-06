import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { AuthForm } from "./AuthForm";
import ko from "@/messages/ko.json";

// dashboard.test.tsx와 동일 패턴 — openapi-fetch가 전역 fetch 참조를 내부 캡처하므로
// vi.stubGlobal("fetch", ...)는 안 먹는다. 클라이언트 팩토리 자체를 모킹한다.
const { postCalls, accountCalls } = vi.hoisted(() => ({ postCalls: vi.fn(), accountCalls: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: accountCalls }));
vi.mock("@/lib/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client");
  return {
    ...actual,
    createManagementClient: () => ({ POST: postCalls }),
  };
});

const push = vi.fn();
const refresh = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, refresh }),
}));

const loginLabels = {
  title: "로그인",
  email: "이메일",
  password: "비밀번호",
  submit: "로그인",
  alt: "계정이 없으신가요? 가입",
  altHref: "signup",
  error: "이메일 또는 비밀번호가 올바르지 않습니다.",
  serverError: "일시적인 오류가 발생했습니다.",
};

const signupLabels = {
  title: "시작하기",
  email: "이메일",
  password: "비밀번호",
  name: "이름(선택)",
  submit: "가입하기",
  alt: "이미 계정이 있으신가요? 로그인",
  altHref: "login",
  // signup 페이지는 이 키에 422(입력값 오류) 전용 문구를 채운다(로그인의 401 문구와는 다름) —
  // 컴포넌트는 항상 labels.error만 읽으므로 실제 페이지 배선과 동일하게 여기서 값을 바꾼다.
  error: "이메일 형식과 비밀번호를 확인해 주세요.",
  serverError: "일시적인 오류가 발생했습니다.",
  blurb: "빠르게 시작하세요.",
  noCard: "신용카드 없이 무료로 시작",
  terms: "가입하면 약관에 동의하는 것으로 간주됩니다.",
  sentMessage: "가입 요청이 접수되었습니다. 이제 로그인할 수 있습니다.",
};

describe("AuthForm — login", () => {
  beforeEach(() => {
    postCalls.mockReset();
    push.mockReset();
    refresh.mockReset();
  });

  it("공급자 라벨이나 SSO 구성이 없으면 버튼을 표시하지 않는다", () => {
    render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
    expect(screen.queryByText("GitHub")).not.toBeInTheDocument();
    expect(screen.queryByText("Google")).not.toBeInTheDocument();
    expect(screen.queryByText(/SSO/i)).not.toBeInTheDocument();
  });

  it("호스트 표시에서 경로를 제외하고 잘못된 설정을 숨긴다", () => {
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://console.fixture.invalid:9443/ignored?fixture=yes");
    vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "https://app.fixture.invalid");
    try {
      const view = render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
      expect(screen.getByText("console.fixture.invalid:9443")).toBeInTheDocument();
      const legacyRecovery = { until: "2030-01-01T00:00:00Z", loginURL: "https://console.fixture.invalid/ko/login" };
      view.rerender(<AuthForm locale="ko" mode="login" labels={loginLabels} legacyRecovery={legacyRecovery} />);
      expect(screen.getByText("app.fixture.invalid")).toBeInTheDocument();
      expect(screen.queryByText("console.fixture.invalid:9443")).not.toBeInTheDocument();
      vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "not-an-origin");
      view.rerender(<AuthForm locale="ko" mode="login" labels={loginLabels} legacyRecovery={legacyRecovery} />);
      expect(screen.queryByText("app.fixture.invalid")).not.toBeInTheDocument();
      expect(screen.getByLabelText("이메일")).toBeInTheDocument();
    } finally { vi.unstubAllEnvs(); }
  });

  it("성공하면 로그인 API를 호출하고 대시보드로 이동한다", async () => {
    postCalls.mockResolvedValue({
      data: { user: { id: "1", email: "a@b.com", name: "A" }, memberships: [] },
      response: new Response(null, { status: 200 }),
    });
    render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "correct-horse-1" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));

    await waitFor(() => expect(push).toHaveBeenCalledWith("/ko/dashboard"));
    expect(refresh).toHaveBeenCalled();
    expect(postCalls).toHaveBeenCalledWith("/api/auth/login", {
      body: { email: "a@b.com", password: "correct-horse-1" },
    });
  });

  it("401이면 자격증명 오류를 보인다", async () => {
    postCalls.mockResolvedValue({ error: undefined, response: new Response(null, { status: 401 }) });
    render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "wrong" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await waitFor(() =>
      expect(screen.getByText("이메일 또는 비밀번호가 올바르지 않습니다.")).toBeInTheDocument(),
    );
    expect(push).not.toHaveBeenCalled();
  });

  it("5xx면 일반 서버 오류를 보인다(자격증명 오류와 구분)", async () => {
    postCalls.mockResolvedValue({ error: undefined, response: new Response(null, { status: 503 }) });
    render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "x" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await waitFor(() => expect(screen.getByText("일시적인 오류가 발생했습니다.")).toBeInTheDocument());
  });

  it("떠난 로그인 폼의 늦은 응답으로 다른 화면을 이동시키지 않는다", async () => {
    let complete!: (value: { data: object; response: Response }) => void;
    postCalls.mockImplementation(() => new Promise(resolve => { complete = resolve; }));
    const view = render(<AuthForm locale="ko" mode="login" labels={loginLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "current-password" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    view.unmount();
    await act(async () => { complete({ data: {}, response: new Response(null, { status: 200 }) }); });
    expect(push).not.toHaveBeenCalled(); expect(refresh).not.toHaveBeenCalled();
  });

  it("SSO와 비밀번호 요청 중 다른 로그인 수단을 함께 잠그고 실패하면 복원한다", async () => {
    let rejectSSO!: (reason: Error) => void;
    accountCalls.mockReset();
    accountCalls.mockImplementation((_locale: string, path: string) => path === "/api/auth/social/providers"
      ? Promise.resolve({ providers: ["github"] }) : new Promise((_resolve, reject) => { rejectSSO = reject; }));
    history.replaceState(null, "", "/ko/login?next=%2Fko%2Finvite#token=dummy-invitation");
    try {
      render(<AuthForm locale="ko" mode="login" labels={{ ...loginLabels, social: ko.auth.social, passkey: "패스키로 로그인", ssoLogin: "SSO로 로그인", ssoSlug: "조직 식별자" }} />);
      const github = await screen.findByRole("button", { name: "GitHub 계정으로 로그인" });
      fireEvent.click(screen.getByRole("button", { name: "SSO로 로그인" }));
      const slug = screen.getByRole("textbox", { name: "조직 식별자" });
      fireEvent.change(slug, { target: { value: "my-team" } }); fireEvent.submit(slug.closest("form")!);
      expect(screen.getByRole("button", { name: /^로그인$/ })).toBeDisabled();
      expect(screen.getByRole("button", { name: "패스키로 로그인" })).toBeDisabled();
      expect(github).toBeDisabled();
      await act(async () => { rejectSSO(new Error("fixture failure")); });
      expect(github).toBeEnabled();
      let finishPassword!: (value: { response: Response }) => void;
      postCalls.mockImplementation(() => new Promise(resolve => { finishPassword = resolve; }));
      fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
      fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "current-password" } });
      fireEvent.click(screen.getByRole("button", { name: /^로그인$/ }));
      for (const button of screen.getAllByRole("button", { name: "SSO로 로그인" })) expect(button).toBeDisabled();
      expect(github).toBeDisabled();
      await act(async () => { finishPassword({ response: new Response(null, { status: 401 }) }); });
      for (const button of screen.getAllByRole("button", { name: "SSO로 로그인" })) expect(button).toBeEnabled();
      expect(github).toBeEnabled();
    } finally { history.replaceState(null, "", "/"); }
  });

  it("소셜 로그인을 다시 시작하면 이전 callback 취소 안내를 지운다", async () => {
    let fail!: (reason: Error) => void;
    accountCalls.mockReset();
    accountCalls.mockImplementation((_locale: string, path: string) => path.endsWith("/providers")
      ? Promise.resolve({ providers: ["github"] }) : new Promise((_resolve, reject) => { fail = reject; }));
    render(<AuthForm locale="ko" mode="login" socialState="canceled" labels={{ ...loginLabels, social: ko.auth.social, pending: ko.auth.social.pending }} />);
    expect(screen.getByText(ko.auth.social.canceled)).toBeInTheDocument();
    fireEvent.click(await screen.findByRole("button", { name: "GitHub 계정으로 로그인" }));
    try {
      expect(screen.queryByText(ko.auth.social.canceled)).not.toBeInTheDocument();
      expect(screen.getByRole("status")).toHaveTextContent(ko.auth.social.pending);
    }
    finally { await act(async () => { fail(new Error("fixture failure")); }); }
    expect(screen.getByText(ko.auth.social.failed)).toBeInTheDocument();
  });

  it("패스키 실패를 이메일·비밀번호 오류로 안내하지 않는다", async () => {
    const passkeys = await import("@/lib/auth/passkeys");
    const login = vi.spyOn(passkeys, "loginWithPasskey").mockRejectedValue(new Error("fixture failure"));
    try {
      const passkeyError = "패스키 로그인을 완료하지 못했습니다.";
      render(<AuthForm locale="ko" mode="login" labels={{ ...loginLabels, passkey: "패스키로 로그인", passkeyError }} />);
      fireEvent.click(screen.getByRole("button", { name: "패스키로 로그인" }));
      await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(passkeyError));
      expect(screen.queryByText(loginLabels.error)).not.toBeInTheDocument();
      expect(screen.queryByText("fixture failure")).not.toBeInTheDocument();
    } finally { login.mockRestore(); }
  });

  it("구 호스트의 비밀번호 MFA에서도 소셜 로그인 없이 다른 방법으로 돌아간다", async () => {
    postCalls.mockResolvedValue({ data: { requiresTOTP: true }, response: new Response(null, { status: 202 }) });
    render(<AuthForm locale="ko" mode="login" legacyRecovery={{ until: "2030-01-01T00:00:00Z", loginURL: "https://console.fixture.invalid/ko/login" }}
      labels={{ ...loginLabels, totpCode: "인증 코드", recoveryCode: "복구 코드", otherMethods: ko.auth.social.otherMethods }} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "fixture@example.invalid" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "fixture-password" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await screen.findByLabelText("인증 코드");
    fireEvent.click(screen.getByRole("button", { name: ko.auth.social.otherMethods }));
    expect(screen.getByLabelText("이메일")).toBeInTheDocument();
    expect(screen.queryByLabelText("인증 코드")).not.toBeInTheDocument();
    expect(screen.queryByText("GitHub")).not.toBeInTheDocument();
    expect(postCalls).toHaveBeenCalledTimes(1);
  });

  it.each([{ providers: ["github"] }, { providers: [] }])("callback 재시도는 수단 선택으로 돌아가며 자동 로그인하지 않는다: $providers", async ({ providers }) => {
    accountCalls.mockReset(); accountCalls.mockResolvedValue({ providers });
    history.replaceState({ entry: "login-fixture" }, "", "/ko/login?social=failed&next=%2Fko%2Finvite#token=dummy-invitation");
    try {
      render(<AuthForm locale="ko" mode="login" socialState="failed" labels={{ ...loginLabels, social: ko.auth.social }} />);
      await act(async () => { await Promise.resolve(); });
      fireEvent.click(screen.getByRole("button", { name: ko.auth.social.retry }));
      expect(screen.queryByText(ko.auth.social.failed)).not.toBeInTheDocument();
      expect(providers.length ? screen.getByRole("button", { name: "GitHub 계정으로 로그인" }) : screen.getByLabelText("이메일")).toHaveFocus();
      expect(accountCalls.mock.calls.some(call => String(call[1]).endsWith("/start"))).toBe(false);
      expect(window.location.search).toBe("?next=%2Fko%2Finvite");
      expect(window.location.hash).toBe("#token=dummy-invitation");
      expect(history.state).toEqual({ entry: "login-fixture" });
    } finally { history.replaceState(null, "", "/"); }
  });
});

describe("AuthForm — signup", () => {
  beforeEach(() => {
    postCalls.mockReset();
  });

  it("회사명·역할 선택 필드를 렌더하지 않는다(백엔드 SignupRequest에 없음)", () => {
    render(<AuthForm locale="ko" mode="signup" labels={signupLabels} />);
    expect(screen.queryByLabelText(/회사/)).not.toBeInTheDocument();
    expect(screen.getByLabelText("이름(선택)")).toBeInTheDocument();
    expect(screen.getByLabelText("이메일")).toBeInTheDocument();
    expect(screen.getByLabelText("비밀번호")).toBeInTheDocument();
  });

  it("성공하면 실제 signup API를 호출하고(빈 이름은 생략) 접수 메시지를 보인다", async () => {
    postCalls.mockResolvedValue({
      data: { message: "가입 요청이 접수되었습니다." },
      response: new Response(null, { status: 202 }),
    });
    render(<AuthForm locale="ko" mode="signup" labels={signupLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "new@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "correct-horse-battery-1" } });
    fireEvent.click(screen.getByRole("button", { name: "가입하기" }));

    await waitFor(() => expect(screen.getByRole("status")).toHaveTextContent(signupLabels.sentMessage));
    expect(postCalls).toHaveBeenCalledWith("/api/auth/signup", {
      body: { email: "new@b.com", password: "correct-horse-battery-1", name: undefined },
    });
  });

  it("이름을 입력하면 trim해서 함께 보낸다", async () => {
    postCalls.mockResolvedValue({
      data: { message: "가입 요청이 접수되었습니다." },
      response: new Response(null, { status: 202 }),
    });
    render(<AuthForm locale="ko" mode="signup" labels={signupLabels} />);
    fireEvent.change(screen.getByLabelText("이름(선택)"), { target: { value: "  진재명  " } });
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "new@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "correct-horse-battery-1" } });
    fireEvent.click(screen.getByRole("button", { name: "가입하기" }));

    await waitFor(() =>
      expect(postCalls).toHaveBeenCalledWith("/api/auth/signup", {
        body: { email: "new@b.com", password: "correct-horse-battery-1", name: "진재명" },
      }),
    );
  });

  it("422면 입력값 확인 오류를 보인다", async () => {
    // 이메일 값은 서버가 422로 거부하는 상황을 흉내내는 것이 목적이라, jsdom의 type="email" 네이티브
    // 검증(형식이 틀리면 submit 이벤트 자체가 안 일어남)을 피하기 위해 문법상 유효한 값을 쓴다.
    postCalls.mockResolvedValue({ error: undefined, response: new Response(null, { status: 422 }) });
    render(<AuthForm locale="ko" mode="signup" labels={signupLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "weak@example.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "short" } });
    fireEvent.click(screen.getByRole("button", { name: "가입하기" }));
    await waitFor(() => expect(screen.getByText(signupLabels.error)).toBeInTheDocument());
    expect(screen.queryByRole("status")).not.toBeInTheDocument();
  });

  it("5xx면 일반 서버 오류를 보인다(입력값 오류와 구분)", async () => {
    postCalls.mockResolvedValue({ error: undefined, response: new Response(null, { status: 503 }) });
    render(<AuthForm locale="ko" mode="signup" labels={signupLabels} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "correct-horse-battery-1" } });
    fireEvent.click(screen.getByRole("button", { name: "가입하기" }));
    await waitFor(() => expect(screen.getByText(signupLabels.serverError)).toBeInTheDocument());
  });
});


describe("AuthForm — TOTP", () => {
  it("does not navigate until the second factor succeeds", async () => {
    push.mockReset(); refresh.mockReset();
    postCalls.mockResolvedValue({ data: { requiresTOTP: true }, response: new Response(null, { status: 202 }) });
    accountCalls.mockResolvedValue({});
    render(<AuthForm locale="ko" mode="login" labels={{ ...loginLabels, totpCode: "인증 코드", recoveryCode: "복구 코드" }} />);
    fireEvent.change(screen.getByLabelText("이메일"), { target: { value: "a@b.com" } });
    fireEvent.change(screen.getByLabelText("비밀번호"), { target: { value: "current-password" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await waitFor(() => expect(screen.getByLabelText("인증 코드")).toBeInTheDocument());
    expect(push).not.toHaveBeenCalled();
    expect(screen.queryByLabelText("비밀번호")).not.toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("인증 코드"), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await waitFor(() => expect(accountCalls).toHaveBeenCalledWith("ko", "/api/auth/login/totp", "POST", { code: "123456" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/ko/dashboard"));
  });

  it("소셜 callback의 MFA 화면에서 비밀번호를 다시 요구하지 않는다", async () => {
    push.mockReset(); refresh.mockReset(); accountCalls.mockReset(); accountCalls.mockResolvedValue({});
    history.replaceState(null, "", "/ko/login?social=totp");
    render(<AuthForm locale="ko" mode="login" socialState="totp" labels={{ ...loginLabels, social: ko.auth.social, totpCode: "인증 코드", recoveryCode: "복구 코드" }} />);
    expect(screen.queryByLabelText("비밀번호")).not.toBeInTheDocument();
    expect(screen.getByText(ko.auth.social.mfa)).toBeInTheDocument();
    expect(screen.queryByRole("link", { name: loginLabels.alt })).not.toBeInTheDocument();
    fireEvent.change(screen.getByLabelText("인증 코드"), { target: { value: "123456" } });
    fireEvent.click(screen.getByRole("button", { name: "로그인" }));
    await waitFor(() => expect(accountCalls).toHaveBeenCalledWith("ko", "/api/auth/login/totp", "POST", { code: "123456" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/ko/dashboard"));
    history.replaceState(null, "", "/");
  });
});
