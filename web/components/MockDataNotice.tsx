/// 예시/목업 데이터 고지 — 실 레지스트리 연동(#222) 전까지 예시 패키지·지표를 보여주는
/// 공개 페이지(카탈로그 등)에 붙인다. 정직성 규율: 가공 수치를 고지 없이 렌더하지 않는다.
export function MockDataNotice({ text }: { text: string }) {
  return (
    <p className="mb-6 rounded-lg border border-line bg-surface px-4 py-2 text-xs text-ink-2">
      {text}
    </p>
  );
}
