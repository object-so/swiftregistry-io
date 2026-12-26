import { selectOption } from "@/test/select-option";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { JFrogManager } from "@/components/JFrogManager";
import type { OrgMembership } from "@/lib/api/orgs";
import JFrogPage from "./page";
import ko from "@/messages/ko.json";
import en from "@/messages/en.json";
import ja from "@/messages/ja.json";

const { get, post, remove, session, orgs, redirect } = vi.hoisted(() => ({
  get: vi.fn(), post: vi.fn(), remove: vi.fn(), session: vi.fn(), orgs: vi.fn(), redirect: vi.fn(),
}));
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ GET: get, POST: post, DELETE: remove }) }));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: session,
  authenticatedGet: async (path: string) => Response.json(path.endsWith("/config") ? preview : path.endsWith("/sync") ? { state: "idle" } : [item]),
}));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: orgs }));
vi.mock("next/navigation", () => ({ redirect }));
const assign = vi.fn();
Object.defineProperty(window, "location", { value: { assign }, writable: true });
const org: OrgMembership = { id: "00000000-0000-0000-0000-0000000000a1", name: "Acme", slug: "acme", role: "owner" };
const item = { id: "j1", organizationID: org.id, name: "Acme Swift", baseURL: "https://acme.jfrog.io/swift", repositoryKey: "swift-virtual", storeType: "virtual", authReference: { kind: "environmentVariable", identifier: "JFROG_TOKEN" } };
const preview = { registries: '{"registries":{"[default]":{"url":"https://acme.jfrog.io/swift"}}}', credentialHint: "Use JFROG_TOKEN" };
const t = getDictionary("ko").jfrogIntegration;
const result = (data: unknown, status = 200) => ({ data: status < 400 ? data : undefined, error: status >= 400 ? data : undefined, response: { ok: status < 400, status } });

beforeEach(() => {
  vi.clearAllMocks();
  session.mockResolvedValue({ user: { id: "u1" }, memberships: [] }); orgs.mockResolvedValue([org]);
  get.mockImplementation((path: string) => Promise.resolve(result(path.endsWith("/config") ? preview : path.endsWith("/sync") ? { state: "idle" } : [item])));
  post.mockResolvedValue(result(item, 201)); remove.mockResolvedValue(result(undefined, 204));
});

async function mount(locale = "ko", memberships: OrgMembership[] = [org]) {
  const dictionary = getDictionary(locale);
  render(<JFrogManager locale={locale} labels={dictionary.jfrogIntegration} copyLabels={dictionary.codeBlock} orgs={memberships} />);
  if (memberships.length) await screen.findByText(item.name);
}
function fill(url = "https://acme.jfrog.io/swift") {
  for (const [field, value] of [["name", "New integration"], ["baseURL", url], ["repositoryKey", "swift"], ["identifier", "TOKEN_NAME"]] as const) {
    fireEvent.change(screen.getByLabelText(t.fields[field]), { target: { value } });
  }
}
function create() { fireEvent.click(screen.getByRole("button", { name: t.create })); }

describe("JFrog dashboard", () => {
  it.each(locales)("%s 페이지·미리보기·동기화 상태를 렌더한다", async (locale) => {
    const dictionary = getDictionary(locale);
    render(await JFrogPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: org.id }) }));
    expect(screen.getByRole("heading", { level: 1, name: dictionary.jfrogIntegration.title })).toBeInTheDocument();
    expect(await screen.findByText(preview.registries)).toBeInTheDocument();
    expect(get).not.toHaveBeenCalled();
    // 안내 문구는 API 의 (한국어 고정) 문자열이 아니라 화면 언어의 문구로 만든다.
    expect(screen.getByText(dictionary.jfrogIntegration.credentialHints.environmentVariable.replace("{name}", "JFROG_TOKEN"))).toBeInTheDocument();
    expect(screen.queryByText(preview.credentialHint)).not.toBeInTheDocument();
    expect(await screen.findByText(dictionary.jfrogIntegration.syncStates.idle)).toBeInTheDocument();
    expect(screen.getByRole("button", { name: dictionary.jfrogIntegration.syncAction })).toBeDisabled();
    expect(screen.getByRole("button", { name: dictionary.codeBlock.copy })).toBeEnabled();
  });

  it("페이지 진입 시 세션을 다시 확인한다", async () => {
    session.mockResolvedValue(null); redirect.mockImplementationOnce(() => { throw new Error("redirect"); });
    await expect(JFrogPage({ params: Promise.resolve({ locale: "ja" }), searchParams: Promise.resolve({ org: org.id }) })).rejects.toThrow("redirect");
    expect(redirect).toHaveBeenCalledWith("/ja/login"); expect(orgs).not.toHaveBeenCalled();
  });

  it("빈 값과 HTTP URL을 서버 호출 전에 거부한다", async () => {
    await mount(); create(); expect(screen.getByRole("alert")).toHaveTextContent(t.errors.required);
    fill("http://acme.jfrog.io/swift"); create(); expect(screen.getByRole("alert")).toHaveTextContent(t.errors.https);
    expect(post).not.toHaveBeenCalled();
  });

  it("필수 필드 각각의 공백 값을 거부한다", async () => {
    await mount();
    for (const field of ["name", "baseURL", "repositoryKey", "identifier"] as const) {
      fill(); fireEvent.change(screen.getByLabelText(t.fields[field]), { target: { value: "  " } }); create();
      expect(screen.getByRole("alert")).toHaveTextContent(t.errors.required);
    }
    expect(post).not.toHaveBeenCalled();
  });

  it("참조 종류와 저장소 유형을 전송하고 생성 결과를 표시한다", async () => {
    await mount(); fill();
    post.mockResolvedValue(result({ ...item, id: "j2", name: "New integration" }, 201));
    selectOption(screen.getByLabelText(t.fields.kind), t.authKinds.keychainReference);
    selectOption(screen.getByLabelText(t.fields.storeType), t.storeTypes.remote); create();
    expect(await screen.findByText(t.created)).toBeInTheDocument();
    expect(screen.getByText("New integration")).toBeInTheDocument();
    expect(post).toHaveBeenCalledWith("/api/orgs/{id}/integrations/jfrog", expect.objectContaining({
      params: { path: { id: org.id } }, body: { name: "New integration", baseURL: item.baseURL, repositoryKey: "swift", storeType: "remote", authReference: { kind: "keychainReference", identifier: "TOKEN_NAME" } },
    }));
    expect(screen.getByLabelText(t.fields.name)).toHaveValue("");
  });

  it.each([409, 422, 404])("생성 %i 응답을 로케일 오류로 표시한다", async (status) => {
    await mount(); post.mockResolvedValue(result({ detail: "private raw error" }, status)); fill(); create();
    expect(await screen.findByRole("alert")).toHaveTextContent(status === 409 ? t.errors.conflict : status === 422 ? t.errors.invalid : t.errors.notFound);
    expect(document.body.textContent).not.toContain("private raw error");
  });

  it.each(["ok", "unauthorized", "forbidden", "unreachable", "blocked", "unexpected"] as const)("%s 점검 결과와 토큰 비노출", async (status) => {
    await mount(); const secret = "one-shot-secret";
    // 토큰을 보낸 «ok» 가 그대로 성공으로 보이려면 서버가 유효성을 확인해 줘야 한다(authenticated: true).
    post.mockResolvedValue(result({ status, detail: secret, reachable: true, authenticated: status === "ok" ? true : null }));
    const input = screen.getByLabelText(t.token);
    expect(input).toHaveAttribute("type", "password"); expect(input).toHaveAttribute("autocomplete", "off");
    fireEvent.change(input, { target: { value: secret } }); fireEvent.click(screen.getByRole("button", { name: t.test }));
    expect(await screen.findByText(t.results[status])).toBeInTheDocument();
    expect(post).toHaveBeenCalledWith("/api/orgs/{id}/integrations/jfrog/{integrationId}/test-connection", { params: { path: { id: org.id, integrationId: item.id } }, body: { token: secret } });
    expect(input).toHaveValue(""); expect(document.body.innerHTML).not.toContain(secret);
    expect(screen.getByText(t.results[status]).closest('[aria-live="polite"]')).toBeInTheDocument();
  });

  it.each(["http-error", "network-error"])("%s 뒤에도 토큰을 지우고 예외 내용을 표시하지 않는다", async (mode) => {
    await mount(); const secret = "failed-test-secret";
    if (mode === "http-error") post.mockResolvedValue(result({ detail: secret }, 422)); else post.mockRejectedValue(new Error(secret));
    fireEvent.change(screen.getByLabelText(t.token), { target: { value: secret } });
    fireEvent.click(screen.getByRole("button", { name: t.test }));
    await screen.findByRole("alert"); expect(screen.getByLabelText(t.token)).toHaveValue(""); expect(document.body.innerHTML).not.toContain(secret);
  });

  it("토큰을 보냈는데 유효성이 확인되지 않은 2xx 는 성공으로 표시하지 않는다", async () => {
    await mount(); post.mockResolvedValue(result({ status: "ok", reachable: true, authenticated: null }));
    fireEvent.change(screen.getByLabelText(t.token), { target: { value: "some-token" } });
    fireEvent.click(screen.getByRole("button", { name: t.test }));
    expect(await screen.findByText(t.results.okUnverified)).toBeInTheDocument();
    expect(screen.queryByText(t.results.ok)).not.toBeInTheDocument();
  });

  it("토큰이 없으면 빈 본문으로 점검한다", async () => {
    await mount(); post.mockResolvedValue(result({ status: "ok" })); fireEvent.click(screen.getByRole("button", { name: t.test }));
    await screen.findByText(t.results.ok); expect(post.mock.calls[0][1].body).toEqual({});
  });

  it("삭제 성공 시 목록과 토큰 입력을 제거한다", async () => {
    await mount(); fireEvent.change(screen.getByLabelText(t.token), { target: { value: "deleted-secret" } });
    fireEvent.click(screen.getByRole("button", { name: `${t.remove}: ${item.name}` }));
    await waitFor(() => expect(screen.queryByText(item.name)).not.toBeInTheDocument());
    expect(screen.getByText(t.empty)).toBeInTheDocument(); expect(document.body.innerHTML).not.toContain("deleted-secret");
    expect(remove).toHaveBeenCalledWith("/api/orgs/{id}/integrations/jfrog/{integrationId}", { params: { path: { id: org.id, integrationId: item.id } } });
  });

  it("다른 조직 선택 시 이전 조직의 입력과 응답을 폐기한다", async () => {
    await mount("ko", [org, { ...org, id: "o2", name: "Other", slug: "other" }]);
    fireEvent.change(screen.getByLabelText(t.token), { target: { value: "old-org-secret" } });
    get.mockResolvedValue(result([])); selectOption(screen.getByLabelText(t.organization), "Other");
    await screen.findByText(t.empty); expect(document.body.innerHTML).not.toContain("old-org-secret");
    expect(get).toHaveBeenLastCalledWith("/api/orgs/{id}/integrations/jfrog", { params: { path: { id: "o2" } } });
  });

  it("멤버에게 소유자 전용 작업을 비활성화한다", async () => {
    await mount("ko", [{ ...org, role: "member" }]);
    for (const name of [t.create, t.test, `${t.remove}: ${item.name}`]) expect(screen.getByRole("button", { name })).toBeDisabled();
    expect(screen.getByLabelText(t.token)).toBeDisabled(); expect(screen.getByText(t.ownerOnly)).toBeInTheDocument();
  });

  it("목록 장애를 빈 목록으로 숨기지 않는다", async () => {
    get.mockResolvedValue(result({}, 404));
    render(<JFrogManager locale="ko" labels={t} copyLabels={getDictionary("ko").codeBlock} orgs={[org]} />);
    expect(await screen.findByRole("alert")).toHaveTextContent(t.errors.notFound); expect(screen.queryByText(t.empty)).not.toBeInTheDocument();
  });

  it("세션 만료 시 로그인으로 이동한다", async () => {
    await mount(); post.mockResolvedValue(result({}, 401)); fill(); create();
    await waitFor(() => expect(assign).toHaveBeenCalledWith("/ko/login"));
  });

  it("조직이 없으면 생성 폼을 보여주지 않는다", async () => {
    await mount("ko", []); expect(screen.getByText(t.noOrg)).toBeInTheDocument(); expect(get).not.toHaveBeenCalled();
  });

  it("세 로케일의 전체 메시지 키 구조가 같다", () => {
    function keys(value: object, prefix = ""): string[] {
      return Object.entries(value).flatMap(([key, child]) => child && typeof child === "object" ? keys(child, `${prefix}${key}.`) : [`${prefix}${key}`]).sort();
    }
    expect(keys(en)).toEqual(keys(ko)); expect(keys(ja)).toEqual(keys(ko));
  });
});
