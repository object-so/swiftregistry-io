import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import TroubleshootingPage from "./page";

async function renderPage(locale: string) {
  render(await TroubleshootingPage({ params: Promise.resolve({ locale }) }));
}

describe("TroubleshootingPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.troubleshooting.title }),
    ).toBeInTheDocument();
    // 첫 섹션 제목이 렌더된다.
    expect(
      screen.getByText(t.troubleshooting.sections[0].title),
    ).toBeInTheDocument();
    // ci로 돌아가는 링크(실존 라우트). ci.title에 "(CI)" 괄호가 있어 정규식 대신 부분일치 함수로.
    expect(
      screen.getByRole("link", { name: (name) => name.includes(t.ci.title) }),
    ).toHaveAttribute("href", `/${locale}/docs/ci`);
  });
});
