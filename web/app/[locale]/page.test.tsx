import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import LandingPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  return render(await LandingPage({ params: Promise.resolve({ locale }) }));
}

describe("LandingPage", () => {
  it.each(locales)("%s 로케일의 정직한 섹션을 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    const { container } = await renderPage(locale);

    // 유일한 h1 — 2줄 타이틀(title1 + accent title2).
    const h1 = screen.getByRole("heading", { level: 1 });
    expect(h1.textContent).toContain(t.home.title1);
    expect(h1.textContent).toContain(t.home.title2);

    // 정직한 섹션(문제/해결/보안)이 렌더된다 — 각 섹션의 고유 제목으로 확인.
    expect(screen.getByText(t.home.problemTitle)).toBeInTheDocument();
    expect(screen.getByText(t.home.solTitle)).toBeInTheDocument();
    expect(screen.getByText(t.home.secTitle)).toBeInTheDocument();

    // 정직하게 재구성한 예시 패키지 라벨("신뢰함" 프레이밍 아님).
    expect(screen.getByText(t.home.examplesLabel)).toBeInTheDocument();

    // 조작·과장된 문구가 존재하지 않는다(보안 제품 정직성 게이트).
    const text = container.textContent ?? "";
    expect(text).not.toContain("Trusted by");
    expect(text).not.toContain("9×");
    expect(text).not.toContain("9x");
    expect(text).not.toContain("Benchmark");
  });
});
