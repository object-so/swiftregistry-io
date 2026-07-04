import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import UseCasesPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await UseCasesPage({ params: Promise.resolve({ locale }) }));
}

describe("UseCasesPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const u = getDictionary(locale).useCases;
    await renderPage(locale);

    // 인트로 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: u.ucTitle }),
    ).toBeInTheDocument();
    // 최소 하나의 케이스 제목(h2).
    expect(
      screen.getByRole("heading", { level: 2, name: u.cases[0].title }),
    ).toBeInTheDocument();
    // Pain/Flow/Impact 라벨은 텍스트로 의미를 전달한다(색만으로 상태를 전달하지 않음).
    // 케이스마다 반복되므로 getAllByText로 존재만 검증한다.
    expect(screen.getAllByText(u.ucPain).length).toBeGreaterThan(0);
    expect(screen.getAllByText(u.ucFlow).length).toBeGreaterThan(0);
    expect(screen.getAllByText(u.ucImpact).length).toBeGreaterThan(0);
  });
});
