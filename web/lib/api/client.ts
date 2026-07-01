import createClient from "openapi-fetch";
import type { paths as ManagementPaths } from "./management";
import type { paths as RegistryPaths } from "./registry";

// 호스트 분리(에픽 #64): 관리 API(auth/org/token)는 app 호스트, SwiftPM read API는 registry 호스트.
// NEXT_PUBLIC_* 는 빌드타임 인라인이며, 끝 슬래시는 이중 슬래시를 만들 수 있어 제거한다.
/// 베이스 URL 해석 — 미설정이면 즉시 명확하게 실패한다. 빈 값으로 만든 상대 URL은 서버 컨텍스트
/// (RSC/route handler)에서 `new Request("/path")` TypeError로 크래시하고, 브라우저에서도 이 앱 오리진에
/// API가 없어(rewrites/프록시 없음) 404 HTML만 받는 죽은 경로다 — 조용한 실패보다 설정 누락을 드러낸다.
export function resolveBaseUrl(name: string, raw: string | undefined): string {
  const base = (raw ?? "").replace(/\/+$/, "");
  if (!base) {
    throw new Error(
      `${name} 가 설정되지 않았습니다 — API 클라이언트는 절대 베이스 URL이 필요합니다(.env.example 참고).`,
    );
  }
  return base;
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
  const client = createClient<ManagementPaths>({
    baseUrl: resolveBaseUrl(
      "NEXT_PUBLIC_APP_BASE_URL",
      process.env.NEXT_PUBLIC_APP_BASE_URL,
    ),
    credentials: "include",
  });
  client.use(localeMiddleware(locale));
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
