import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import EnterprisePage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await EnterprisePage({ params: Promise.resolve({ locale }) }));
}

describe("EnterprisePage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const e = getDictionary(locale).enterprise;
    await renderPage(locale);

    // 히어로 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: e.heroTitle }),
    ).toBeInTheDocument();
    // 최소 하나의 엔터프라이즈 기능.
    expect(screen.getByText(e.features[0])).toBeInTheDocument();
    // "No GitHub required" 섹션 제목(로케일별).
    expect(screen.getByText(e.ng.title)).toBeInTheDocument();
    // 접근성: 상태를 색이 아니라 "PASS" 텍스트로도 전달한다.
    expect(screen.getAllByText("PASS").length).toBe(e.ng.results.length);
    // 접근성: 네트워크 토폴로지의 내부/공용 구분을 색 외에 범례로도 전달한다(WCAG 1.4.1).
    expect(screen.getByText(e.netLegend)).toBeInTheDocument();
  });
});
