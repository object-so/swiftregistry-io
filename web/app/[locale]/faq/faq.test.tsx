import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import FaqPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await FaqPage({ params: Promise.resolve({ locale }) }));
}

describe("FaqPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.faq.title }),
    ).toBeInTheDocument();
    // 부제(디자인 리프레시로 추가).
    expect(screen.getByText(t.faq.sub)).toBeInTheDocument();
    // 첫 항목의 질문·답변이 렌더된다.
    expect(screen.getByText(t.faq.items[0].q)).toBeInTheDocument();
    expect(screen.getByText(t.faq.items[0].a)).toBeInTheDocument();
  });
});
