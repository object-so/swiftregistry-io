import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { mockMirrors, mockMirrorMappings, mockMirrorReport } from "@/lib/api/mock";
import MirrorsPage from "./page";

// page.tsx는 이제 순수 콘텐츠만 반환하지만(#230, 셸은 (app)/layout.tsx로 이동), next/navigation을
// 참조하는 하위 컴포넌트가 없더라도 테스트 환경에서 해당 모듈 자체는 안전하게 모킹해 둔다.
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  redirect: vi.fn(),
}));

// page.tsx가 클라이언트 네비게이션 재인증 가드로 getSessionUser()를 직접 호출한다(#230,
// Codex #287 지적) — next/headers의 cookies()는 실제 요청 스코프 밖(vitest)에서 호출되면
// 던지므로, 세션 조회 자체를 모킹해 인증된 사용자로 통과시킨다.
vi.mock("@/lib/auth/session", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/auth/session")>();
  return {
    ...actual,
    getSessionUser: vi.fn().mockResolvedValue({
      user: { id: "u1", email: "dev@example.com", name: "Dev" },
      memberships: [],
    }),
  };
});

vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn(async () => [
  { id: "00000000-0000-0000-0000-0000000000a1", name: "Acme", slug: "acme", role: "owner" },
]) }));

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await MirrorsPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: "00000000-0000-0000-0000-0000000000a1" }) }));
}

describe("MirrorsPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const m = getDictionary(locale).mirrors;
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: m.title }),
    ).toBeInTheDocument();
    expect(screen.getByText(m.sampleNote)).toBeInTheDocument();

    // (a) pass/fail 리포트 — 픽스처는 FAIL이므로 상태를 색이 아니라 "실패" 텍스트 라벨로 전달한다(WCAG 1.4.1).
    expect(screen.getByText(m.report.heading)).toBeInTheDocument();
    expect(screen.getByText(m.report.fail)).toBeInTheDocument();
    expect(
      screen.getByText(
        m.report.violations.replace("{count}", String(mockMirrorReport.violationCount)),
      ),
    ).toBeInTheDocument();

    // 최소 하나 이상의 의존성 상태가 텍스트 배지로 보인다(resolved 2건, registry_miss 1건).
    expect(screen.getAllByText(m.report.status.resolved)).toHaveLength(2);
    expect(screen.getByText(m.report.status.registry_miss)).toBeInTheDocument();
    expect(screen.getByText(m.report.status.not_public)).toBeInTheDocument();

    // 무효 URL 섹션.
    expect(screen.getByText(m.report.invalidHeading)).toBeInTheDocument();
    expect(
      screen.getByText(mockMirrorReport.invalidURLs[0]),
    ).toBeInTheDocument();

    // (b) 미러 프로필(엔드포인트) + 저장소별 매핑 목록.
    expect(screen.getByText(m.profilesHeading)).toBeInTheDocument();
    // 프로필 엔드포인트 라벨(company-ios) + kind 배지(Git)가 보인다.
    expect(screen.getByText(mockMirrors[0].name)).toBeInTheDocument();
    expect(screen.getAllByText(m.kind.git).length).toBeGreaterThan(0);
    // 매핑 헤딩 + 원본 저장소 URL(swift-log)이 보인다.
    // 원본 URL은 리포트·매핑 목록·mirrors.json에 중복 등장하므로 존재만 확인한다.
    expect(screen.getByText(m.mappingsHeading)).toBeInTheDocument();
    expect(
      screen.getAllByText(mockMirrorMappings[0].original).length,
    ).toBeGreaterThan(0);
  });
});
