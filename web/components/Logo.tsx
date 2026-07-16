/// Swift Registry 워드마크 — 오렌지 "S" 타일 + "Swift Registry." (마침표 오렌지).
/// `iconOnly`: 타일만 렌더(#230 AppShell의 아이콘 전용 좁은 사이드바 — 텍스트 워드마크가
/// 좁은 폭을 넘쳐 콘텐츠를 가리는 걸 막는다, Codex #287 지적).
export function Logo({ iconOnly = false }: { iconOnly?: boolean } = {}) {
  return (
    <span className="inline-flex items-center gap-2">
      <span className="grid size-7 shrink-0 place-items-center rounded-md bg-accent text-base font-extrabold text-on-accent">
        S
      </span>
      {iconOnly ? null : (
        <span className="text-base font-extrabold tracking-tight text-ink">
          Swift Registry<span className="text-accent">.</span>
        </span>
      )}
    </span>
  );
}
