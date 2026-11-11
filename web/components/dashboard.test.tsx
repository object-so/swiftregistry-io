import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { NewOrgForm } from "./NewOrgForm";
import { TokenManager } from "./TokenManager";
import { getDictionary } from "@/lib/i18n";
import { selectOption } from "@/test/select-option";

// POST /api/orgs를 openapi-fetch 결과 형태({data,error,response})로 흉내낸다 — fetch 자체를
// stub하면 openapi-fetch가 내부에서 캡처한 참조를 우회 못 해 실제 네트워크 요청을 시도한다.
// vi.mock 팩토리는 import보다 앞으로 호이스팅되므로 일반 top-level 변수를 클로저로 참조하면
// 초기화 순서 오류가 날 수 있다 — vi.hoisted()로 감싸 팩토리와 같은 시점에 끌어올린다(#222 Codex 지적).
const { postOrgs, deleteOrgs, getOrgs } = vi.hoisted(() => ({ postOrgs: vi.fn(), deleteOrgs: vi.fn(), getOrgs: vi.fn() }));
vi.mock("@/lib/api/client", async () => {
  const actual = await vi.importActual<typeof import("@/lib/api/client")>("@/lib/api/client");
  return {
    ...actual,
    createManagementClient: () => ({ POST: postOrgs, DELETE: deleteOrgs, GET: getOrgs }),
  };
});

// TokenManager는 401에서 window.location.assign으로 이동한다(NewOrgForm과 동일 패턴) — jsdom의
// 실제 navigation을 막기 위해 spy로 교체.
const assignSpy = vi.fn();
Object.defineProperty(window, "location", {
  value: { ...window.location, assign: assignSpy },
  writable: true,
});

const orgLabels = {
  orgName: "조직 이름",
  slug: "슬러그",
  slugHint: "hint",
  claimScope: "scope 점유",
  claimScopeHint: "hint2",
  submit: "만들기",
  cancel: "취소",
  errName: "이름 필요",
  errSlug: "잘못된 슬러그",
  errSlugLen: "너무 김",
  errConflict: "이미 사용 중",
  errReservedScope: "예약된 scope",
  errServer: "서버 오류",
  successTitle: "생성됨",
  successBody: "완료",
  noScopeBody: "scope 미점유",
  publishHint: "발행",
  copy: "복사",
  copied: "복사됨",
  failed: "실패",
  region: "코드",
  backHref: "dashboard",
  backLabel: "대시보드",
};

// router.refresh는 이 폼이 성공 시 호출하지만 컴포넌트 트리 안전을 위해 모킹.
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

describe("NewOrgForm", () => {
  function fill(name: string, slug: string) {
    render(<NewOrgForm locale="ko" labels={orgLabels} />);
    fireEvent.change(screen.getByLabelText("조직 이름"), {
      target: { value: name },
    });
    fireEvent.change(screen.getByLabelText("슬러그"), {
      target: { value: slug },
    });
    fireEvent.click(screen.getByRole("button", { name: "만들기" }));
  }

  it("이름이 비면 에러를 보인다", () => {
    fill("", "acme");
    expect(screen.getByText("이름 필요")).toBeInTheDocument();
  });

  it("대문자·시작 하이픈 슬러그는 거부한다", () => {
    fill("Acme", "-Bad");
    expect(screen.getByText("잘못된 슬러그")).toBeInTheDocument();
  });

  it("scope 점유 시 39자 초과 슬러그를 거부한다", () => {
    fill("Acme", "a".repeat(40));
    expect(screen.getByText("너무 김")).toBeInTheDocument();
  });

  it("연속/꼬리 하이픈 슬러그를 거부한다(서버 org slug 문법)", () => {
    // claim on/off 무관하게 연속 하이픈은 서버가 거부하므로 클라이언트도 막는다.
    fill("Acme", "a--b");
    expect(screen.getByText("잘못된 슬러그")).toBeInTheDocument();
  });

  it("claim 해제해도 꼬리 하이픈 슬러그를 거부한다", () => {
    render(<NewOrgForm locale="ko" labels={orgLabels} />);
    fireEvent.click(screen.getByRole("checkbox")); // claim off
    fireEvent.change(screen.getByLabelText("조직 이름"), {
      target: { value: "Acme" },
    });
    fireEvent.change(screen.getByLabelText("슬러그"), {
      target: { value: "acme-" },
    });
    fireEvent.click(screen.getByRole("button", { name: "만들기" }));
    expect(screen.getByText("잘못된 슬러그")).toBeInTheDocument();
  });

  describe("POST /api/orgs 연동", () => {
    it("성공 시 패키지 준비 화면으로 연결하며 게시 완료로 표시하지 않는다", async () => {
      postOrgs.mockResolvedValue({
        data: { id: "1", name: "Acme", slug: "acme" },
        response: new Response(null, { status: 201 }),
      });
      fill("Acme", "acme");
      await waitFor(() => expect(screen.getByText("생성됨")).toBeInTheDocument());
      expect(screen.getByRole("link", { name: /패키지 만들기/ })).toHaveAttribute("href", "/ko/dashboard/packages/new?org=1");
      expect(screen.queryByText(/package-registry publish/)).not.toBeInTheDocument();
    });

    it("409 충돌이면 구체적 오류를 보인다", async () => {
      postOrgs.mockResolvedValue({
        error: { title: "conflict" },
        response: new Response(null, { status: 409 }),
      });
      fill("Acme", "acme");
      await waitFor(() => expect(screen.getByText("이미 사용 중")).toBeInTheDocument());
    });

    it("예약 scope 문제 유형이면 slug 필드에 전용 안내를 붙인다", async () => {
      // 🔴 상태 코드가 아니라 RFC 9457 `type` 으로 구별해야 한다. 상태만 보고 "일시적 오류"로
      // 뭉개면 사용자는 **절대 통과할 수 없는 입력을 계속 재시도**하게 된다(#322 리뷰 지적).
      postOrgs.mockResolvedValue({
        error: {
          type: "https://swiftregistry.io/problems/reserved-scope",
          title: "Unprocessable Entity",
          status: 422,
          detail: "예약된 scope입니다",
        },
        response: new Response(null, { status: 422 }),
      });
      fill("API Org", "api");
      await waitFor(() => expect(screen.getByText("예약된 scope")).toBeInTheDocument());
      // 대조: 일반 서버 오류로 뭉개지지 않았는가 — 이게 이 수정의 핵심이다.
      expect(screen.queryByText("서버 오류")).not.toBeInTheDocument();
    });

    it("5xx면 일반 서버 오류를 보인다", async () => {
      postOrgs.mockResolvedValue({
        error: undefined,
        response: new Response(null, { status: 503 }),
      });
      fill("Acme", "acme");
      await waitFor(() => expect(screen.getByText("서버 오류")).toBeInTheDocument());
    });
  });
});

describe("TokenManager", () => {
  const dialogMethods = ["showModal", "close"] as const;
  const originalDialogs = dialogMethods.map(name => Object.getOwnPropertyDescriptor(HTMLDialogElement.prototype, name));
  beforeAll(() => {
    // shortcut: jsdom models open/close only; modal focus isolation requires Playwright.
    if (!HTMLDialogElement.prototype.showModal) Object.defineProperty(HTMLDialogElement.prototype, "showModal", {
      configurable: true, value: function (this: HTMLDialogElement) { this.setAttribute("open", ""); },
    });
    if (!HTMLDialogElement.prototype.close) Object.defineProperty(HTMLDialogElement.prototype, "close", {
      configurable: true, value: function (this: HTMLDialogElement) { this.removeAttribute("open"); },
    });
  });
  afterAll(() => dialogMethods.forEach((name, index) => {
    const descriptor = originalDialogs[index];
    if (descriptor) Object.defineProperty(HTMLDialogElement.prototype, name, descriptor);
    else Reflect.deleteProperty(HTMLDialogElement.prototype, name);
  }));
  const dictionary = getDictionary("ko");
  const packageID = "58600000-0000-0000-0000-000000000004";
  const labels = {
    ...dictionary.tokens,
    ...dictionary.codeBlock,
    create: "토큰 발급",
    nameLabel: "토큰 이름",
    namePlaceholder: "ci",
    createdOnce: "한 번만 표시",
    revoke: "폐기",
    revoked: "폐기됨",
    lastUsed: "마지막",
    never: "없음",
    empty: "없음",
    scopes: "권한",
    errServer: "서버 오류",
    copy: "복사",
    copied: "복사됨",
    failed: "실패",
    region: "코드",
  };

  beforeEach(() => {
    getOrgs.mockReset();
    getOrgs.mockResolvedValue({
      data: [{ id: packageID, scope: "acme", name: "networkkit", visibility: "private" }],
      response: new Response(null, { status: 200 }),
    });
    postOrgs.mockReset();
    deleteOrgs.mockReset();
    assignSpy.mockReset();
  });

  async function selectPackage(publish = false) {
    fireEvent.click(await screen.findByRole("checkbox", { name: "acme.networkkit" }));
    if (publish) selectOption(screen.getByRole("combobox", { name: /acme.networkkit/ }), labels.publish);
  }

  it("토큰을 발급하면 원본을 1회 표시한다", async () => {
    postOrgs.mockResolvedValue({
      data: { id: "t1", name: "ci-publish", token: "swr_abc123", scopes: ["package:read", "package:publish"],
        packages: [{ packageID, permission: "publish" }] },
      response: new Response(null, { status: 201 }),
    });
    render(<TokenManager locale="ko" orgId="org1" initial={[]} labels={labels} />);
    fireEvent.change(screen.getByLabelText("토큰 이름"), {
      target: { value: "ci-publish" },
    });
    await selectPackage(true);
    fireEvent.click(screen.getByRole("button", { name: "토큰 발급" }));
    await waitFor(() => expect(screen.getByText("한 번만 표시")).toBeInTheDocument());
    expect(screen.getByText("swr_abc123")).toBeInTheDocument();
    expect(postOrgs).toHaveBeenCalledWith("/api/orgs/{id}/tokens", {
      params: { path: { id: "org1" } },
      body: { name: "ci-publish", scopes: ["package:read", "package:publish"], packages: [{ packageID, permission: "publish" }] },
    });
  });

  it("발급 5xx면 일반 서버 오류를 보인다", async () => {
    postOrgs.mockResolvedValue({ error: undefined, response: new Response(null, { status: 503 }) });
    render(<TokenManager locale="ko" orgId="org1" initial={[]} labels={labels} />);
    fireEvent.change(screen.getByLabelText("토큰 이름"), { target: { value: "ci" } });
    await selectPackage();
    fireEvent.click(screen.getByRole("button", { name: "토큰 발급" }));
    await waitFor(() => expect(screen.getByText("서버 오류")).toBeInTheDocument());
  });

  it("발급 401이면 로그인으로 이동한다", async () => {
    postOrgs.mockResolvedValue({ error: undefined, response: new Response(null, { status: 401 }) });
    render(<TokenManager locale="ko" orgId="org1" initial={[]} labels={labels} />);
    fireEvent.change(screen.getByLabelText("토큰 이름"), { target: { value: "ci" } });
    await selectPackage();
    fireEvent.click(screen.getByRole("button", { name: "토큰 발급" }));
    await waitFor(() => expect(assignSpy).toHaveBeenCalledWith("/ko/login"));
  });

  it("폐기하면 폐기됨 배지를 보인다", async () => {
    deleteOrgs.mockResolvedValue({ response: new Response(null, { status: 204 }) });
    render(
      <TokenManager
        locale="ko"
        orgId="org1"
        initial={[
          { id: "t1", name: "old", scopes: ["read"], lastUsedAt: null, revoked: false },
        ]}
        labels={labels}
      />,
    );
    // revoke 버튼은 토큰명으로 구분되는 접근명을 가진다("폐기: old").
    fireEvent.click(screen.getByRole("button", { name: "폐기: old" }));
    fireEvent.click(screen.getByRole("button", { name: /^폐기$/ }));
    await waitFor(() => expect(screen.getByText("폐기됨")).toBeInTheDocument());
    expect(deleteOrgs).toHaveBeenCalledWith("/api/orgs/{id}/tokens/{tokenId}", {
      params: { path: { id: "org1", tokenId: "t1" } },
    });
  });

  it("폐기 5xx면 일반 서버 오류를 보이고 폐기됨으로 바뀌지 않는다", async () => {
    deleteOrgs.mockResolvedValue({ error: undefined, response: new Response(null, { status: 503 }) });
    render(
      <TokenManager
        locale="ko"
        orgId="org1"
        initial={[
          { id: "t1", name: "old", scopes: ["read"], lastUsedAt: null, revoked: false },
        ]}
        labels={labels}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "폐기: old" }));
    fireEvent.click(screen.getByRole("button", { name: /^폐기$/ }));
    await waitFor(() => expect(screen.getByText("서버 오류")).toBeInTheDocument());
    expect(screen.queryByText("폐기됨")).not.toBeInTheDocument();
  });
});
