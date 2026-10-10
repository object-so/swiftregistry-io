/// 호스트 분리(에픽 #64): 공개 사이트는 `swiftregistry.io`, 대시보드/인증은 `app.swiftregistry.io`.
/// 따라서 로그인/가입/대시보드 링크는 공개 사이트 상대경로가 아니라 **app 베이스 URL**로 만들어야
/// 공개 오리진에서 대시보드를 서빙하지 않는다.
// 끝 슬래시는 흔한 base URL 표기지만 그대로 두면 `https://app...//ko/login` 이중 슬래시가 되어
// 미들웨어 로케일 검사를 우회한다 → 제거한다.
const APP_BASE = (process.env.NEXT_PUBLIC_APP_BASE_URL ?? "").replace(/\/+$/, "");

/// 대시보드/인증(app 호스트) 절대 URL. `NEXT_PUBLIC_APP_BASE_URL` 미설정 시 상대경로로 폴백
/// (단일 호스트 로컬 개발). 앱도 공개 사이트와 동일한 `[locale]` 라우팅을 따르므로 locale을 포함해
/// 언어를 보존한다.
export function appHref(path: string): string {
  const p = path.startsWith("/") ? path : `/${path}`;
  return `${APP_BASE}${p}`;
}

const PUBLIC_BASE = (process.env.NEXT_PUBLIC_PUBLIC_BASE_URL ?? "").replace(/\/+$/, "");

/// 공개 사이트(public 호스트) 절대 URL — `appHref`의 반대 방향. app 호스트의 화면(billing 등)에서
/// 공개 마케팅 페이지(contact-sales 등)로 갈 때 쓴다. 상대경로로 두면 app 오리진에서 공개 페이지를
/// 서빙하게 되어 호스트 분리가 깨진다. `NEXT_PUBLIC_PUBLIC_BASE_URL` 미설정 시 상대경로로 폴백
/// (단일 호스트 로컬 개발).
export function publicHref(path: string): string {
  const p = path.startsWith("/") ? path : `/${path}`;
  return `${PUBLIC_BASE}${p}`;
}
