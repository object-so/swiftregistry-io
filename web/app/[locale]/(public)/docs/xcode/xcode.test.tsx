import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import XcodePage from "./page";

async function renderPage(locale: string) {
  render(await XcodePage({ params: Promise.resolve({ locale }) }));
}

describe("XcodePage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.xcode.title }),
    ).toBeInTheDocument();
    // 첫 단계 제목이 렌더된다.
    expect(screen.getByText(t.xcode.steps[0].title)).toBeInTheDocument();
    // migration으로 돌아가는 링크(실존 라우트).
    expect(
      screen.getByRole("link", { name: new RegExp(t.migration.title) }),
    ).toHaveAttribute("href", `/${locale}/docs/migration`);
  });
});
