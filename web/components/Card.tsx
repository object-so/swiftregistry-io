import type { HTMLAttributes } from "react";

/// 공통 카드 — Object DS: 1px 보더 + 14px 라운드 + surface 표면(다크/라이트 토큰에 반응).
export function Card({
  className = "",
  ...props
}: HTMLAttributes<HTMLDivElement>) {
  return (
    <div
      {...props}
      className={`sr-card rounded-lg border border-line bg-surface ${className}`}
    />
  );
}
