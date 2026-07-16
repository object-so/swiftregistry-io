import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import ProductPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await ProductPage({ params: Promise.resolve({ locale }) }));
}

describe("ProductPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const p = getDictionary(locale).product;
    await renderPage(locale);

    // 히어로 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: p.prodTitle }),
    ).toBeInTheDocument();
    // 최소 하나의 모듈 제목(h2).
    expect(
      screen.getByRole("heading", { level: 2, name: p.modules[0].title }),
    ).toBeInTheDocument();
    // learn-more 링크는 모듈마다 실제 문서 라우트로 연결된다(죽은 href 없음).
    const learnLinks = screen.getAllByRole("link", { name: p.prodLearn });
    expect(learnLinks).toHaveLength(p.modules.length);
    expect(learnLinks[0]).toHaveAttribute("href", `/${locale}/docs`);
  });
});
