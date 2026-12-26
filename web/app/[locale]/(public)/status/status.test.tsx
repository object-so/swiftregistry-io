import { render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { getPublicIncidents } from "@/lib/api/public-incidents";
import { readIncidentHistory } from "@/lib/api/incident-document";
import StatusPage from "./page";

vi.mock("next/headers", () => ({ headers: async () => new Headers({ "x-forwarded-for": "203.0.113.1" }) }));
vi.mock("@/lib/api/incident-document", () => ({ readIncidentHistory: vi.fn() }));
vi.mock("@/lib/api/public-incidents", () => ({ getPublicIncidents: vi.fn() }));
beforeEach(() => { vi.clearAllMocks(); vi.mocked(readIncidentHistory).mockResolvedValue({ kind: "found", value: [] }); });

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
    // 빈 응답이 확인된 후에만 빈 기록을 표시한다.
    expect(screen.getByText(t.status.pastIncidents)).toBeInTheDocument();
    expect(await screen.findByText(t.status.noIncidents)).toBeInTheDocument();
    // 정직성(Codex 지적 반영): 실측 모니터링 없이 "정상 작동 중" 배너·컴포넌트별
    // 운영중 배지·가공 가동률(%)을 표시하지 않는다 — 페이지 전체가 하나의 정직한
    // 대기 상태 메시지로 통일된다.
    expect(screen.queryByText(/%$/)).not.toBeInTheDocument();
    expect(screen.getByText(t.status.monitoringPending)).toBeInTheDocument();
    // 비공개 저장소로 가는 링크를 두지 않는다(방문자에게 404).
    expect(screen.queryByRole("link")).not.toBeInTheDocument();
  });
});

it("reads history on the server without calling the browser API", async () => {
  await StatusPage({ params: Promise.resolve({ locale: "en" }) });
  expect(readIncidentHistory).toHaveBeenCalledWith("en", "203.0.113.1");
  expect(getPublicIncidents).not.toHaveBeenCalled();
});
it("keeps monitoring pending and never claims empty history when the API is unavailable", async () => {
  vi.mocked(readIncidentHistory).mockResolvedValue({ kind: "unavailable" });
  await renderPage("en");await screen.findByRole("alert");
  expect(screen.getByText(getDictionary("en").status.monitoringPending)).toBeInTheDocument();
  expect(screen.queryByText(getDictionary("en").status.noIncidents)).not.toBeInTheDocument();
});
