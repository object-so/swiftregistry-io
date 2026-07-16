import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import ApiPage from "./page";

async function renderPage(locale: string) {
  render(await ApiPage({ params: Promise.resolve({ locale }) }));
}

describe("ApiPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.api.title }),
    ).toBeInTheDocument();
    // 첫 엔드포인트 제목(GET /{scope}/{name})이 렌더된다.
    expect(
      screen.getByText(t.api.sections[0].title),
    ).toBeInTheDocument();
    // troubleshooting으로 돌아가는 링크(실존 라우트).
    expect(
      screen.getByRole("link", {
        name: (name) => name.includes(t.troubleshooting.title),
      }),
    ).toHaveAttribute("href", `/${locale}/docs/troubleshooting`);
  });
});
