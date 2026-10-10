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
    expect(screen.getByText(t.status.noIncidents)).toBeInTheDocument();
    // 정직성(Codex 지적 반영): 실측 모니터링 없이 "정상 작동 중" 배너·컴포넌트별
    // 운영중 배지·가공 가동률(%)을 표시하지 않는다 — 페이지 전체가 하나의 정직한
    // 대기 상태 메시지로 통일된다.
    expect(screen.queryByText(/%$/)).not.toBeInTheDocument();
    expect(screen.getByText(t.status.monitoringPending)).toBeInTheDocument();
    // 비공개 저장소로 가는 링크를 두지 않는다(방문자에게 404).
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });
});
