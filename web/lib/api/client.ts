import createClient from "openapi-fetch";
import type { paths as ManagementPaths } from "./management";
import type { paths as RegistryPaths } from "./registry";
import { configuredHostMigration } from "../host-migration";

// 호스트 분리(에픽 #64): 관리 API(auth/org/token)는 app 호스트, SwiftPM read API는 registry 호스트.
// NEXT_PUBLIC_* 는 빌드타임 인라인이며, 끝 슬래시는 이중 슬래시를 만들 수 있어 제거한다.
/// 베이스 URL 해석. 서버 컨텍스트(RSC/route handler)에서 빈 값은 `new Request("/path")` TypeError로
/// 크래시하므로 미설정이면 즉시 명확하게 실패한다 — 조용한 실패보다 설정 누락을 드러낸다.
/// 브라우저에서는 same-origin(빈 문자열 base → 상대 경로)으로 폴백한다: next.config.ts의
/// rewrites(#222)가 /api/*를 API_INTERNAL_URL로 프록시하므로 더 이상 죽은 경로가 아니고, 단일
/// 호스트 개발(ALLOW_SINGLE_HOST_DEV, NEXT_PUBLIC_APP_BASE_URL을 의도적으로 비움)에서 로그인이
/// 동작하려면 필요하다(#222 Codex 지적 — 이전엔 이 모드에서 로그인 자체가 항상 실패했다).
export function resolveBaseUrl(name: string, raw: string | undefined): string {
  const base = (raw ?? "").replace(/\/+$/, "");
  if (base) return base;
  if (typeof window !== "undefined") return "";
  throw new Error(
    `${name} 가 설정되지 않았습니다 — API 클라이언트는 절대 베이스 URL이 필요합니다(.env.example 참고).`,
  );
}

export function resolveManagementBaseUrl(): string {
  const migration = configuredHostMigration();
  // An open legacy tab must keep its recovery and CSRF handshake on the retiring origin.
  if (migration && typeof window !== "undefined" && window.location.origin === migration.legacy.origin) return migration.legacy.origin;
  return resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
}

/// 모든 요청에 현재 로케일을 Accept-Language로 붙이는 미들웨어.
function localeMiddleware(locale: string) {
  return {
    onRequest({ request }: { request: Request }) {
      request.headers.set("Accept-Language", locale);
      return request;
    },
  };
}

/// 관리 API(가입·로그인·조직·토큰) 클라이언트 — app 호스트, 세션 쿠키 동봉.
/// 주의: 호출 오리진이 app 호스트와 다르면 credentialed CORS 구성이 서버에 선행돼야 한다(#69).
export function createManagementClient(locale = "ko") {
  const baseUrl = resolveManagementBaseUrl();
  const client = createClient<ManagementPaths>({
    baseUrl,
    credentials: "include",
    cache: "no-store",
  });
  client.use(localeMiddleware(locale));
  client.use({
    async onRequest({ request }: { request: Request }) {
      if (["GET", "HEAD", "OPTIONS"].includes(request.method)) return request;
      const response = await fetch(`${baseUrl}/api/auth/csrf`, {
        credentials: "include", cache: "no-store", headers: { "Accept-Language": locale },
      });
      if (!response.ok) throw new ApiError(response.status, undefined);
      const body = await response.json() as { token?: unknown };
      if (typeof body.token !== "string" || !/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/.test(body.token)) {
        throw new ApiError(503, undefined);
      }
      request.headers.set("X-CSRF-Token", body.token);
      return request;
    },
  });
  return client;
}

/// SwiftPM 레지스트리 read API 클라이언트 — registry 호스트(공개 read는 인증 선택).
export function createRegistryClient(locale = "ko") {
  const client = createClient<RegistryPaths>({
    baseUrl: resolveBaseUrl(
      "NEXT_PUBLIC_REGISTRY_BASE_URL",
      process.env.NEXT_PUBLIC_REGISTRY_BASE_URL,
    ),
  });
  client.use(localeMiddleware(locale));
  return client;
}

export type ManagementClient = ReturnType<typeof createManagementClient>;
export type RegistryClient = ReturnType<typeof createRegistryClient>;

/// API 오류 — HTTP 상태와 (가능하면) RFC 9457 Problem 본문을 담는다.
export class ApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly body: unknown,
  ) {
    // management/registry 두 클라이언트가 공용하므로 특정 API 이름을 박지 않는다.
    super(`API 요청 실패 (HTTP ${status})`);
    this.name = "ApiError";
  }
}

/// openapi-fetch 결과(`{ data, error, response }`)를 풀어 성공이면 data를, 실패면 ApiError를 던진다.
/// 페이지/컴포넌트에서 try/catch 한 곳으로 에러를 모으기 위한 얇은 래퍼.
export async function unwrap<T>(
  result: Promise<{ data?: T; error?: unknown; response: Response }>,
): Promise<T> {
  const { data, error, response } = await result;
  if (!response.ok || error !== undefined) {
    throw new ApiError(response.status, error ?? data);
  }
  return data as T;
}
