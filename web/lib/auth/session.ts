import { cache } from "react";
import { cookies } from "next/headers";
import type { components } from "@/lib/api/management";

export type Me = components["schemas"]["Me"];

export const SESSION_COOKIE_NAME = "swr_session";

/// 대시보드 인증 가드용 세션 조회 — 서버 컴포넌트 전용. `next.config.ts`의 rewrites는 브라우저
/// fetch에만 적용되므로(#222), 여기서는 API_INTERNAL_URL로 직접 호출하고 쿠키를 명시적으로 전달한다.
/// `cache()`로 감싸 같은 렌더 트리(layout+page)에서 중복 호출돼도 fetch는 한 번만 나간다.
export const getSessionUser = cache(async (): Promise<Me | null> => {
  const store = await cookies();
  const session = store.get(SESSION_COOKIE_NAME);
  if (!session) return null;

  const base = process.env.API_INTERNAL_URL;
  if (!base) {
    throw new Error(
      "API_INTERNAL_URL 이 설정되지 않았습니다 — 대시보드 인증 가드에 필요합니다(.env.example 참고).",
    );
  }

  const response = await fetch(`${base.replace(/\/+$/, "")}/api/auth/me`, {
    headers: { Cookie: `${SESSION_COOKIE_NAME}=${session.value}` },
    cache: "no-store",
  });
  // 401만 "미인증"으로 취급해 로그인으로 보낸다. 5xx/기타 예상 밖 상태를 같은 취급하면 API 장애 시
  // 인증된 사용자까지 로그아웃된 것처럼 로그인 화면에 갇힌다(#222 Codex 지적) — throw해 [locale]/
  // error.tsx 에러 바운더리(#237)가 장애임을 보여주게 한다.
  if (response.status === 401) return null;
  if (!response.ok) {
    throw new Error(`세션 조회 실패(GET /api/auth/me → ${response.status})`);
  }
  return (await response.json()) as Me;
});
