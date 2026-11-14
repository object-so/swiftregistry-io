import { renderToStaticMarkup } from "react-dom/server";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { SSOLogin } from "./SSOLogin";

const { account } = vi.hoisted(() => ({ account: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: account }));
const extra = { locale: "ko", errorLabel: "SSO 로그인 오류" };
beforeEach(() => { account.mockReset(); vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://console.fixture.invalid"); vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "https://app.fixture.invalid"); vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL", "2030-01-01T00:00:00Z"); });
afterEach(() => { vi.unstubAllGlobals(); vi.unstubAllEnvs(); vi.restoreAllMocks(); });

it("SSO 입력을 명시적으로 열고 접어도 조직 식별자를 유지한다", () => {
  render(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...extra} />);
  const toggle = screen.getByRole("button", { name: "SSO로 로그인" });
  expect(toggle).toBeEnabled();
  expect(toggle).toHaveAttribute("aria-expanded", "false");
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
  fireEvent.click(toggle);
  expect(toggle).toHaveAttribute("aria-expanded", "true");
  const input = screen.getByRole("textbox", { name: "조직 식별자" });
  expect(input).toBeRequired();
  expect(input).toHaveAttribute("maxlength", "63");
  fireEvent.change(input, { target: { value: "my-team" } });
  fireEvent.click(toggle); fireEvent.click(toggle);
  expect(screen.getByRole("textbox", { name: "조직 식별자" })).toHaveValue("my-team");
  expect(toggle).toHaveAttribute("type", "button");
});

it("이벤트 처리 준비 전 서버 마크업의 SSO 버튼을 비활성화한다", () => {
  const html = renderToStaticMarkup(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...extra} />);
  expect(html).toMatch(/<button[^>]*disabled=""/);
});

function submit(locale = "ko") {
  render(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...{ ...extra, locale }} />);
  fireEvent.click(screen.getByRole("button", { name: "SSO로 로그인" }));
  const input = screen.getByRole("textbox", { name: "조직 식별자" });
  fireEvent.change(input, { target: { value: "my-team" } });
  fireEvent.submit(input.closest("form")!);
}

it("posts invitation context without putting its token in the IdP URL or browser storage", async () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ja/login?next=%2Fja%2Finvite#token=dummy-invitation"), { assign }));
  const replace = vi.spyOn(history, "replaceState");
  account.mockResolvedValue({ authorizationURL: "https://idp.fixture.invalid/authorize?state=dummy" });
  submit("ja");
  await waitFor(() => expect(account).toHaveBeenCalledWith("ja", "/api/sso/my-team/start", "POST", { returnTo: "/ja/invite#token=dummy-invitation" }));
  await waitFor(() => expect(assign).toHaveBeenCalledWith("https://idp.fixture.invalid/authorize?state=dummy"));
  expect(replace).toHaveBeenCalledWith(null, "", "/ja/login");
  expect(sessionStorage.length).toBe(0); expect(localStorage.length).toBe(0);
});

it("moves a legacy invitation to a fresh primary login before starting SSO", async () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://app.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"), { assign }));
  submit();
  await waitFor(() => expect(assign).toHaveBeenCalledWith("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"));
  expect(account).not.toHaveBeenCalled();
});

it("preserves the existing GET start when there is no valid invitation return", async () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ko/login?next=https%3A%2F%2Fattacker.invalid#token=dummy-invitation"), { assign }));
  submit();
  await waitFor(() => expect(assign).toHaveBeenCalledWith("https://console.fixture.invalid/api/sso/my-team/start"));
  expect(account).not.toHaveBeenCalled();
});

it.each(["en", "ja"])("preserves selected locale for normal SSO %s", async locale => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL(`https://console.fixture.invalid/${locale}/login`), { assign }));
  submit(locale);
  await waitFor(() => expect(assign).toHaveBeenCalledWith(`https://console.fixture.invalid/api/sso/my-team/start?locale=${locale}`));
  expect(account).not.toHaveBeenCalled();
});

it("retains the invitation for retry when the SSO start fails", async () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"), { assign }));
  const replace = vi.spyOn(history, "replaceState");
  account.mockRejectedValue(new Error("fixture failure"));
  submit();
  await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(extra.errorLabel));
  expect(assign).not.toHaveBeenCalled(); expect(replace).not.toHaveBeenCalled();
  expect(screen.getByRole("textbox", { name: "조직 식별자" })).toHaveValue("my-team");
});

it("rejects a non-HTTPS authorization response without navigating or clearing the return", async () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"), { assign }));
  const replace = vi.spyOn(history, "replaceState");
  account.mockResolvedValue({ authorizationURL: "javascript:alert(1)" });
  submit();
  await waitFor(() => expect(screen.getByRole("alert")).toHaveTextContent(extra.errorLabel));
  expect(assign).not.toHaveBeenCalled(); expect(replace).not.toHaveBeenCalled();
});

it("blocks SSO submission while another login method is pending", () => {
  const assign = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"), { assign }));
  const view = render(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...extra} />);
  fireEvent.click(screen.getByRole("button", { name: "SSO로 로그인" }));
  const input = screen.getByRole("textbox", { name: "조직 식별자" });
  fireEvent.change(input, { target: { value: "my-team" } });
  view.rerender(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...extra} disabled />);
  expect(input).toBeDisabled();
  fireEvent.submit(input.closest("form")!);
  expect(account).not.toHaveBeenCalled(); expect(assign).not.toHaveBeenCalled();
});

it("shares SSO pending state and ignores a response after unmount", async () => {
  const assign = vi.fn(), onPending = vi.fn();
  vi.stubGlobal("location", Object.assign(new URL("https://console.fixture.invalid/ko/login?next=%2Fko%2Finvite#token=dummy-invitation"), { assign }));
  let finish!: (value: { authorizationURL: string }) => void;
  account.mockImplementation(() => new Promise(resolve => { finish = resolve; }));
  const view = render(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" {...extra} onPending={onPending} />);
  fireEvent.click(screen.getByRole("button", { name: "SSO로 로그인" }));
  const input = screen.getByRole("textbox", { name: "조직 식별자" });
  fireEvent.change(input, { target: { value: "my-team" } }); fireEvent.submit(input.closest("form")!);
  expect(onPending).toHaveBeenCalledWith(true);
  view.unmount(); finish({ authorizationURL: "https://idp.fixture.invalid/authorize?state=dummy" });
  await new Promise(resolve => setTimeout(resolve, 0));
  expect(assign).not.toHaveBeenCalled(); expect(onPending).not.toHaveBeenCalledWith(false);
});
