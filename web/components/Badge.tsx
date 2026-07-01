import type { ReactNode } from "react";

const STATUS_CLASS = {
  info: "text-info",
  success: "text-success",
  warning: "text-warning",
  error: "text-error",
  neutral: "text-ink-2",
} as const;

export type BadgeStatus = keyof typeof STATUS_CLASS;

/// status 배지 — 컬러 점 + 텍스트 라벨(색만으로 상태를 전달하지 않음, 스크린샷의 "● 정상" 톤).
/// blue(info)/green(success)/yellow(warning)/red(error) = Object DS status 토큰.
export function Badge({
  status = "neutral",
  className = "",
  children,
}: {
  status?: BadgeStatus;
  className?: string;
  children: ReactNode;
}) {
  return (
    <span
      className={`inline-flex items-center gap-1.5 rounded-full border border-line px-2.5 py-0.5 text-xs font-medium ${STATUS_CLASS[status]} ${className}`}
    >
      <span aria-hidden="true" className="size-1.5 rounded-full bg-current" />
      {children}
    </span>
  );
}
