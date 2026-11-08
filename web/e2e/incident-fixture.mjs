// Synthetic #578 view data; never a report about production availability.
export const incidentFixture = {
  id: "fixture-incident-578", severity: "degraded", affected: ["package-downloads", "cdn"],
  title: { ko: "테스트 장애 기록: 패키지 다운로드 지연", en: "Fixture incident: package download delays", ja: "テスト障害記録：パッケージのダウンロード遅延" },
  startedAt: "2026-11-01T00:00:00Z", resolvedAt: "2026-11-01T00:10:00Z",
  updates: [
    { at: "2026-11-01T00:00:00Z", status: "investigating", text: { ko: "테스트 원인을 조사 중입니다.", en: "Investigating the synthetic incident.", ja: "テスト障害の原因を調査しています。" } },
    { at: "2026-11-01T00:10:00Z", status: "resolved", text: { ko: "테스트 복구를 확인했습니다.", en: "Synthetic recovery confirmed.", ja: "テスト復旧を確認しました。" } },
  ],
  rootCause: { ko: "테스트용 원인입니다.", en: "Synthetic cause only.", ja: "テスト用の原因です。" },
  prevention: { ko: "테스트용 재발 방지 설명입니다.", en: "Synthetic prevention notes only.", ja: "テスト用の再発防止策です。" },
};
