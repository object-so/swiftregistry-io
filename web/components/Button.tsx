"use client";

// 계약에 onClick 등 이벤트 핸들러가 포함되므로 클라이언트 컴포넌트다 — 서버 컴포넌트 페이지가
// 핸들러와 함께 렌더해도 RSC 직렬화 에러가 나지 않는다. 정적 링크 CTA는 <a>/<Link>를 그대로 쓴다.
import type { ButtonHTMLAttributes } from "react";

const VARIANT_CLASS = {
  /// 주요 행동(시작하기 등) — Swift 오렌지 채움.
  primary: "bg-accent text-on-accent hover:bg-accent-hover",
  /// 보조 행동 — 1px 보더(Object DS 카드 톤).
  secondary:
    "border border-line text-ink-2 hover:border-line-strong hover:text-ink",
  /// 배경 없는 최소 강조.
  ghost: "text-ink-2 hover:text-ink",
} as const;

export type ButtonVariant = keyof typeof VARIANT_CLASS;

/// 공통 버튼 — 헤더 CTA와 동일한 시각 언어(8~14px 라운드·semibold)를 재사용 컴포넌트로 고정한다.
export function Button({
  variant = "primary",
  className = "",
  type = "button",
  ...props
}: ButtonHTMLAttributes<HTMLButtonElement> & { variant?: ButtonVariant }) {
  return (
    <button
      type={type}
      {...props}
      className={`sr-control inline-flex items-center justify-center gap-2 rounded-lg px-4 py-2 text-sm font-semibold transition-colors disabled:pointer-events-none disabled:opacity-50 ${VARIANT_CLASS[variant]} ${className}`}
    />
  );
}
