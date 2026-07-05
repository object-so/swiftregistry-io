import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import JfrogPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await JfrogPage({ params: Promise.resolve({ locale }) }));
}

describe("JfrogPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const j = getDictionary(locale).jfrog;
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: j.jfTitle }),
    ).toBeInTheDocument();
    // 정직 프레이밍: 로드맵 디스클레이머가 렌더된다.
    expect(screen.getByText(j.jfRoadmapNote)).toBeInTheDocument();
    // 최소 하나의 기능 항목.
    expect(screen.getByText(j.jfFeatures[0])).toBeInTheDocument();
    // 문의 CTA는 존재하는 /contact-sales 라우트로 링크한다.
    expect(screen.getByRole("link", { name: j.jfCta })).toHaveAttribute(
      "href",
      `/${locale}/contact-sales`,
    );
  });
});
