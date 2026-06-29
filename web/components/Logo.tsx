/// Swift Registry 워드마크 — 오렌지 "S" 타일 + "Swift Registry." (마침표 오렌지).
export function Logo() {
  return (
    <span className="inline-flex items-center gap-2">
      <span className="grid size-7 place-items-center rounded-md bg-accent text-base font-extrabold text-on-accent">
        S
      </span>
      <span className="text-base font-extrabold tracking-tight text-ink">
        Swift Registry<span className="text-accent">.</span>
      </span>
    </span>
  );
}
