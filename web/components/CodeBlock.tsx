"use client";

import { useEffect, useRef, useState, type Ref } from "react";

type CopyState = "idle" | "copied" | "failed";

/// 코드블록 — 모노스페이스 코드 표시 + 클립보드 복사 버튼(시각·스크린리더 피드백).
/// docs quickstart의 "설정 복사" 흐름(#67·#70)이 주 사용처다. 라벨은 사용 페이지가 로케일 문자열로
/// 덮어쓴다(기본값은 주도 로케일 ko).
export function CodeBlock({
  code,
  language,
  copyLabel = "복사",
  copiedLabel = "복사됨",
  failedLabel = "복사 실패",
  regionLabel = "코드",
  className = "",
  lineClassName,
  compact = false,
  copyButtonRef,
}: {
  code: string;
  /** 헤더에 표시할 언어/종류 라벨(예: "bash", "json"). 생략 시 표시하지 않는다. */
  language?: string;
  copyLabel?: string;
  copiedLabel?: string;
  failedLabel?: string;
  /** 스크롤 가능한 코드 영역의 접근 가능한 이름(스크린리더용). */
  regionLabel?: string;
  className?: string;
  /// 줄마다 클래스를 붙인다(강조용). 본문은 항상 텍스트 노드로만 렌더한다.
  lineClassName?: (line: string) => string;
  /** 터미널 아래의 단일 명령 복사 막대. 동일한 복사·실패 피드백을 사용한다. */
  compact?: boolean;
  copyButtonRef?: Ref<HTMLButtonElement>;
}) {
  const [state, setState] = useState<CopyState>("idle");
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(
    () => () => {
      if (timer.current) clearTimeout(timer.current);
    },
    [],
  );

  async function copy() {
    try {
      await navigator.clipboard.writeText(code);
      setState("copied");
    } catch {
      // 클립보드 API 불가(비보안 컨텍스트·권한 거부) — 실패를 사용자에게 그대로 알린다.
      setState("failed");
    }
    if (timer.current) clearTimeout(timer.current);
    timer.current = setTimeout(() => setState("idle"), 2000);
  }

  const label =
    state === "copied"
      ? copiedLabel
      : state === "failed"
        ? failedLabel
        : copyLabel;

  if (compact) return <button ref={copyButtonRef} type="button" onClick={copy} aria-live="polite"
    data-copy-state={state} className={`sr-control flex h-11 w-full min-w-0 items-center justify-between gap-3 rounded-[10px] border border-line bg-surface px-3.5 text-left text-sm text-ink-2 transition-colors hover:border-line-strong ${className}`}>
    <span className="min-w-0 truncate font-mono">{code}</span>{" "}<span className="shrink-0 font-semibold">{label}</span>
  </button>;

  return (
    <div
      className={`min-w-0 max-w-full overflow-hidden rounded-lg border border-line bg-surface ${className}`}
    >
      <div className="flex items-center justify-between gap-3 border-b border-line px-4 py-1.5">
        <span className="text-2xs font-medium uppercase tracking-wider text-ink-3">
          {language ?? ""}
        </span>
        {/* 버튼의 보이는 텍스트 자체가 상태를 전달하고, aria-live로 변경이 낭독된다. */}
        <button
          ref={copyButtonRef}
          type="button"
          onClick={copy}
          aria-live="polite"
          data-copy-state={state}
          className="sr-control rounded-md px-2 py-1 text-xs font-semibold text-ink-2 transition-colors hover:text-ink"
        >
          {label}
        </button>
      </div>
      {/* 가로 스크롤 컨테이너는 키보드로도 조작 가능해야 한다(WCAG 2.1.1, axe: scrollable-region-focusable). */}
      <pre
        tabIndex={0}
        role="region"
        aria-label={language ? `${regionLabel} (${language})` : regionLabel}
        className="overflow-x-auto px-4 py-3"
      >
        <code className="font-mono text-sm leading-relaxed text-ink">
          {lineClassName
            ? code.split("\n").map((line, index, lines) => (
                <span key={index} className={lineClassName(line)}>
                  {line}
                  {index < lines.length - 1 ? "\n" : ""}
                </span>
              ))
            : code}
        </code>
      </pre>
    </div>
  );
}
