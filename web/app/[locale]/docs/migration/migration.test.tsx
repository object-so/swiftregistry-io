import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import MigrationPage from "./page";

async function renderPage(locale: string) {
  render(await MigrationPage({ params: Promise.resolve({ locale }) }));
}

describe("MigrationPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.migration.title }),
    ).toBeInTheDocument();
    // 첫 단계 제목이 렌더된다.
    expect(
      screen.getByText(t.migration.steps[0].title),
    ).toBeInTheDocument();
    // quickstart로 돌아가는 링크(실존 라우트).
    expect(
      screen.getByRole("link", { name: new RegExp(t.quickstart.title) }),
    ).toHaveAttribute("href", `/${locale}/docs/quickstart`);
  });
});
