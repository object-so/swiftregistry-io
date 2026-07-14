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
  if (!response.ok) return null;
  return (await response.json()) as Me;
});
