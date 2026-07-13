import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import StatusPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await StatusPage({ params: Promise.resolve({ locale }) }));
}

describe("StatusPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: t.status.title }),
    ).toBeInTheDocument();
    // 과거 인시던트 섹션 — 실 인시던트 리포트 없어 빈 상태 강제(#222 전까지).
    expect(screen.getByText(t.status.pastIncidents)).toBeInTheDocument();
    // 구성 요소 목록이 렌더된다.
    expect(
      screen.getByText(t.status.componentNames.registryApi),
    ).toBeInTheDocument();
    // 정직성: 가공 가동률(%)·90일 히스토리 바는 렌더되지 않는다 — 실측 모니터링(#222)
    // 전까지 빈 상태를 강제한다(과거 인시던트 섹션과 동일 정책).
    expect(screen.queryByText(/%$/)).not.toBeInTheDocument();
    expect(screen.getByText(t.status.uptimeUnavailable)).toBeInTheDocument();
  });
});
