"use client";

import { createManagementClient, unwrap } from "@/lib/api/client";

/// 대시보드 로그아웃(#222) — 세션 쿠키를 지우고 로그인으로 이동. logout은 무인증(idempotent)이라
/// 실패해도(이미 만료 등) 항상 로그인으로 보낸다.
///
/// router.push+router.refresh() 대신 전체 페이지 이동을 쓰는 이유: refresh()는 현재(대시보드)
/// 서버 컴포넌트를 다시 fetch하는데, 이 요청이 로그아웃 응답과 겹치면 프록시가 간헐적으로 503을
/// 반환한다(세션 자체는 정상 삭제됨 — 응답 전달 레이어 문제). 하드 네비게이션은 이 경합을 원천 차단한다.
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
