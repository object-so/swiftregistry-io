import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { mockMirrors, mockMirrorReport } from "@/lib/api/mock";
import MirrorsPage from "./page";

// 서버 컴포넌트(async)는 await로 해석한 JSX를 render한다.
async function renderPage(locale: string) {
  render(await MirrorsPage({ params: Promise.resolve({ locale }) }));
}

describe("MirrorsPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const m = getDictionary(locale).mirrors;
    await renderPage(locale);

    // 제목(로케일별) — 유일한 h1.
    expect(
      screen.getByRole("heading", { level: 1, name: m.title }),
    ).toBeInTheDocument();

    // (a) pass/fail 리포트 — 픽스처는 FAIL이므로 상태를 색이 아니라 "실패" 텍스트 라벨로 전달한다(WCAG 1.4.1).
    expect(screen.getByText(m.report.heading)).toBeInTheDocument();
    expect(screen.getByText(m.report.fail)).toBeInTheDocument();
    expect(
      screen.getByText(
        m.report.violations.replace("{count}", String(mockMirrorReport.violationCount)),
      ),
    ).toBeInTheDocument();

    // 최소 하나 이상의 의존성 상태가 텍스트 배지로 보인다(resolved 2건, registry_miss 1건).
    expect(screen.getAllByText(m.report.status.resolved)).toHaveLength(2);
    expect(screen.getByText(m.report.status.registry_miss)).toBeInTheDocument();
    expect(screen.getByText(m.report.status.not_public)).toBeInTheDocument();

    // 무효 URL 섹션.
    expect(screen.getByText(m.report.invalidHeading)).toBeInTheDocument();
    expect(
      screen.getByText(mockMirrorReport.invalidURLs[0]),
    ).toBeInTheDocument();

    // (b) MirrorProfile 매핑 목록 — 프로필 라벨 + 각 매핑 행 + "Internal" 배지.
    expect(screen.getByText(m.profileName)).toBeInTheDocument();
    expect(screen.getByText(mockMirrors[0].name)).toBeInTheDocument();
    expect(screen.getAllByText(m.internal)).toHaveLength(mockMirrors.length);
  });
});
