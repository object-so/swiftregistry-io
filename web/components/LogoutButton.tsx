"use client";

import { useState } from "react";
import { createManagementClient, unwrap } from "@/lib/api/client";

/// 대시보드 로그아웃(#222) — 세션 쿠키를 지우고 로그인으로 이동.
///
/// 세션 쿠키는 HttpOnly라 클라이언트가 직접 지울 수 없다 — 로그아웃 POST가 성공했을 때만
/// 로그인으로 이동한다. 실패 시(일시적 5xx, 프록시 장애 등) 그대로 이동시키면 쿠키가 실제로는
/// 안 지워졌는데도 로그아웃된 것처럼 보이고, 이후 /dashboard 재방문 시 여전히 인증되는 오해를
/// 준다(#222 Codex 지적) — 대신 에러를 보여주고 재시도할 수 있게 한다.
///
/// router.push+router.refresh() 대신 전체 페이지 이동을 쓰는 이유: 실제 UI 클릭 경로에서만(curl
/// 단독 재현 불가) POST /api/auth/logout이 간헐적으로 503을 반환하는 현상을 관찰했다(성공한
/// 로그아웃 요청 기준으로는 세션이 서버에서 항상 정상 삭제됨 — logout 204 직후 /api/auth/me가
/// 매번 401). 근본 원인은 미확정(응답 전달/프록시 레이어의 경합으로 추정하나 미확인)이라,
/// router.refresh() 제거가 503을 없앤다는 보장은 없다 — 클라이언트 상태를 확실히 리셋하는
/// 방어적 단순화로 남긴다.
export function LogoutButton({
  locale,
  label,
  errorLabel,
}: {
  locale: string;
  label: string;
  errorLabel: string;
}) {
  const [pending, setPending] = useState(false);
  const [error, setError] = useState(false);

  async function handleLogout() {
    setPending(true);
    setError(false);
    try {
      await unwrap(createManagementClient(locale).POST("/api/auth/logout", {}));
      window.location.assign(`/${locale}/login`);
    } catch {
      setError(true);
      setPending(false);
    }
  }

  return (
    <div className="flex shrink-0 flex-wrap items-center gap-2">
      {error && (
        <span role="alert" className="text-xs text-red-500">
          {errorLabel}
        </span>
      )}
      <button
        type="button"
        onClick={handleLogout}
        disabled={pending}
        aria-label={label}
        className="flex shrink-0 items-center gap-2 whitespace-nowrap text-sm font-semibold text-ink-2 transition-colors hover:text-ink disabled:opacity-60"
      >
        <LogoutIcon />
        {/* 아이콘 전용으로 축소되는 좁은 사이드바(#230 AppShell)에서도 aria-label로 이름은
            유지된다 — 라벨 텍스트만 넓은 화면에서 추가로 보인다. */}
        <span className="hidden md:inline">{label}</span>
      </button>
    </div>
  );
}

function LogoutIcon() {
  return (
    <svg
      width="16"
      height="16"
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      <path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4" />
      <path d="M16 17l5-5-5-5M21 12H9" />
    </svg>
  );
}
