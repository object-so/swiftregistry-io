import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { getPublicPackages } from "@/lib/api/release-document";
import PackagesPage from "./page";

vi.mock("next/headers", () => ({ headers: async () => new Headers({ "x-forwarded-for": "127.0.0.1" }) }));
vi.mock("@/lib/api/release-document", () => ({ getPublicPackages: vi.fn() }));
const fixture = { scope: "fixture", name: "mypackage", summary: "Registry result", latestVersion: "1.0.0" };

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다. searchParams는 빈 값(기본 목록).
async function renderPage(locale: string) {
  render(
    await PackagesPage({
      params: Promise.resolve({ locale }),
      searchParams: Promise.resolve({}),
    }),
  );
}

describe("PackagesPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    vi.mocked(getPublicPackages).mockResolvedValueOnce({ kind: "found", packages: [fixture], total: 1 });
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.packages.title }),
    ).toBeInTheDocument();
    // 결과 수(디자인 리프레시로 추가) — 전체 패키지 수를 로케일 포맷으로.
    expect(
      screen.getByText(
        t.packages.count.replace(
          "{n}",
          (1).toLocaleString(locale),
        ),
      ),
    ).toBeInTheDocument();
    // 첫 패키지 카드(요약)가 렌더된다.
    expect(
      screen.getByText(fixture.summary),
    ).toBeInTheDocument();
    // 정직성: 다운로드 수 등 예시 데이터임을 고지한다(#264).
    expect(screen.queryByText(t.packages.mockNotice)).not.toBeInTheDocument();
    expect(getPublicPackages).toHaveBeenLastCalledWith("", 6, 0, locale, "127.0.0.1");
  });
});
