import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import PricingPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await PricingPage({ params: Promise.resolve({ locale }) }));
}

describe("PricingPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.pricing.title }),
    ).toBeInTheDocument();
    // 모든 플랜 이름이 렌더된다.
    for (const plan of t.pricing.plans) {
      expect(
        screen.getByRole("heading", { level: 2, name: plan.name }),
      ).toBeInTheDocument();
    }
    expect(screen.getByText(/9,900/)).toBeInTheDocument();
    const links = screen.getAllByRole("link");
    expect(links).toHaveLength(3);
    for (const link of links) {
      expect(link).toHaveAttribute("href", `/${locale}/contact-sales`);
    }
    for (const link of links) {
      expect(link.getAttribute("href")).not.toContain("github.com");
    }
  });
});
