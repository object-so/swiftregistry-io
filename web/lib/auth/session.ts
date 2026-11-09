import { cache } from "react";
import { cookies, headers } from "next/headers";
import type { components } from "@/lib/api/management";
import { configuredHostMigration } from "@/lib/host-migration";
import { request as httpRequest } from "node:http";
import { request as httpsRequest } from "node:https";
import { Readable } from "node:stream";

export type Me = components["schemas"]["Me"];

export const SESSION_COOKIE_NAME = "swr_session";

/// 서버 컴포넌트에서 세션 쿠키를 실어 API_INTERNAL_URL로 인증된 GET을 보낸다. `next.config.ts`의
/// rewrites는 브라우저 fetch에만 적용되므로(#222) 서버 컴포넌트 자신의 fetch는 이걸 거쳐야 한다.
/// 세션 쿠키가 없으면 즉시 null(요청 자체를 보내지 않음) — 호출부가 미인증 처리를 결정한다.
export async function authenticatedGet(path: string): Promise<Response | null> {
  const store = await cookies();
  const session = store.get(SESSION_COOKIE_NAME);
  if (!session) return null;

  const base = process.env.API_INTERNAL_URL;
  if (!base) {
    throw new Error(
      "API_INTERNAL_URL 이 설정되지 않았습니다 — 대시보드 서버 컴포넌트 fetch에 필요합니다(.env.example 참고).",
    );
  }

  const requestHeaders: Record<string, string> = { Cookie: `${SESSION_COOKIE_NAME}=${session.value}` };
  const migration = configuredHostMigration();
  if (migration) {
    const host = (await headers()).get("host")?.toLowerCase();
    const origin = [migration.primary, migration.legacy].find(url => host === url.host
      || (!url.port && host === `${url.hostname}:${url.protocol === "https:" ? "443" : "80"}`));
    if (!origin) throw new Error("Unrecognized management request host");
    // Preserve the validated realm so the API enforces the legacy deadline and route boundary.
    requestHeaders.Host = origin.host;
    const target = new URL(`${base.replace(/\/+$/, "")}${path}`);
    if (!["http:", "https:"].includes(target.protocol) || target.username || target.password) throw new Error("Invalid internal management URL");
    // Node fetch discards Host; use the native transport for this explicit authority boundary.
    return new Promise<Response>((resolve, reject) => {
      const send = target.protocol === "https:" ? httpsRequest : httpRequest;
      const outgoing = send(target, { method: "GET", headers: requestHeaders, timeout: 300_000 }, incoming => {
        try {
          const responseHeaders = new Headers();
          for (const [name, value] of Object.entries(incoming.headers)) {
            if (value !== undefined) for (const entry of Array.isArray(value) ? value : [value]) responseHeaders.append(name, entry);
          }
          const status = incoming.statusCode ?? 502;
          const body = [204, 205, 304].includes(status) ? null : Readable.toWeb(incoming);
          if (!body) incoming.resume();
          resolve(new Response(body as BodyInit | null, { status, headers: responseHeaders }));
        } catch (error) { incoming.destroy(); reject(error); }
      });
      outgoing.once("error", reject);
      outgoing.once("timeout", () => outgoing.destroy(new Error("Internal management request timed out")));
      outgoing.end();
    });
  }
  return fetch(`${base.replace(/\/+$/, "")}${path}`, {
    headers: requestHeaders,
    cache: "no-store",
  });
}

/// 대시보드 인증 가드용 세션 조회 — 서버 컴포넌트 전용. `cache()`로 감싸 같은 렌더 트리(layout+page)
/// 에서 중복 호출돼도 fetch는 한 번만 나간다.
export const getSessionUser = cache(async (): Promise<Me | null> => {
  const response = await authenticatedGet("/api/auth/me");
  if (!response) return null;
  // 401만 "미인증"으로 취급해 로그인으로 보낸다. 5xx/기타 예상 밖 상태를 같은 취급하면 API 장애 시
  // 인증된 사용자까지 로그아웃된 것처럼 로그인 화면에 갇힌다(#222 Codex 지적) — throw해 [locale]/
  // error.tsx 에러 바운더리(#237)가 장애임을 보여주게 한다.
  if (response.status === 401) return null;
  if (!response.ok) {
    throw new Error(`세션 조회 실패(GET /api/auth/me → ${response.status})`);
  }
  return (await response.json()) as Me;
});
