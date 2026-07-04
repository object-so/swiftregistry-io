import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import TrustPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await TrustPage({ params: Promise.resolve({ locale }) }));
}

describe("TrustPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale).trust;
    await renderPage(locale);

    // 인트로 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.trustTitle }),
    ).toBeInTheDocument();
    // 최소 하나의 신뢰 항목 제목(h2).
    expect(
      screen.getByRole("heading", { level: 2, name: t.items[0].title }),
    ).toBeInTheDocument();
    // 컴플라이언스 섹션 제목.
    expect(
      screen.getByRole("heading", { level: 2, name: t.complianceTitle }),
    ).toBeInTheDocument();
    // 문의 CTA — 접근 가능한 이름 + 전용 /contact-sales 라우트(#231).
    const cta = screen.getByRole("link", { name: t.contactCta });
    expect(cta).toHaveAttribute("href", `/${locale}/contact-sales`);
  });
});
