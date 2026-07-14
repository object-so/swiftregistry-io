"use client";

import { createManagementClient, unwrap } from "@/lib/api/client";

/// 대시보드 로그아웃(#222) — 세션 쿠키를 지우고 로그인으로 이동. logout은 무인증(idempotent)이라
/// 실패해도(이미 만료 등) 항상 로그인으로 보낸다.
///
/// router.push+router.refresh() 대신 전체 페이지 이동을 쓰는 이유: 실제 UI 클릭 경로에서만(curl
/// 단독 재현 불가) POST /api/auth/logout이 간헐적으로 503을 반환하는 현상을 관찰했다(세션 자체는
/// 응답 코드와 무관하게 서버에서 항상 정상 삭제됨 — logout 직후 /api/auth/me가 매번 401).
/// 근본 원인은 미확정(응답 전달/프록시 레이어의 경합으로 추정하나 미확인)이라, router.refresh()
/// 제거가 503을 없앤다는 보장은 없다 — 클라이언트 상태를 확실히 리셋하는 방어적 단순화로 남긴다.
export function LogoutButton({ locale, label }: { locale: string; label: string }) {
  async function handleLogout() {
    try {
      await unwrap(createManagementClient(locale).POST("/api/auth/logout", {}));
    } finally {
      window.location.assign(`/${locale}/login`);
    }
  }

  return (
    <button
      type="button"
      onClick={handleLogout}
      className="shrink-0 whitespace-nowrap text-sm font-semibold text-ink-2 transition-colors hover:text-ink"
    >
      {label}
    </button>
  );
}
