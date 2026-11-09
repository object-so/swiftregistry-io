import { NextRequest, NextResponse } from "next/server";
import { locales, defaultLocale } from "@/lib/i18n";
import { configuredHostMigration, isLegacyHost, usesLegacyHostname, isBillingReturnPath, legacyRecoveryPageAllowed } from "@/lib/host-migration";

// 인증 대시보드 세그먼트 — app 호스트(app.swiftregistry.io)에서만 노출한다. 공개 호스트로 직접 접근하면
// private mock 데이터가 새지 않도록 app 호스트로 redirect 한다(호스트 분리, web/README).
const APP_SEGMENTS = new Set([
  "dashboard",
  "scopes",
  "audit",
  "tokens",
  "billing",
  "team",
  "sso",
  "settings",
  "account",
  "invite",
  "login",
  "signup",
  "onboarding",
  "forgot-password",
  "reset-password",
  "verify-email",
]);

const APP_BASE = (process.env.NEXT_PUBLIC_APP_BASE_URL ?? "").replace(/\/+$/, "");
const APP_HOST = (() => {
  try {
    return APP_BASE ? new URL(APP_BASE).host : "";
  } catch {
    return "";
  }
})();
// APP_HOST 미설정 시 게이트를 열어두지 않는다(fail-closed) — 배포에서 env 누락이 곧
// 공개 호스트 노출이 되는 걸 막는다. 의도적 로컬 단일 호스트 개발만 이 플래그로 예외.
const ALLOW_SINGLE_HOST_DEV = process.env.ALLOW_SINGLE_HOST_DEV === "true";

/// locale 접두 정규화 + 앱 세그먼트 호스트 게이팅.
export function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  const hasLocale = locales.some(
    (l) => pathname === `/${l}` || pathname.startsWith(`/${l}/`),
  );
  if (!hasLocale) {
    const url = request.nextUrl.clone();
    url.pathname = `/${defaultLocale}${pathname === "/" ? "" : pathname}`;
    return NextResponse.redirect(url);
  }

  // /{locale}/{segment}/... 에서 segment가 앱 전용이면 호스트를 검사한다.
  let segment: string;
  try {
    segment = decodeURIComponent(pathname.split("/")[2] ?? "");
  } catch {
    return new NextResponse(null, { status: 404 });
  }
  if (segment && APP_SEGMENTS.has(segment)) {
    if (APP_HOST) {
      const reqHost = request.headers.get("host");
      if (!reqHost) return new NextResponse(null, { status: 404 });
      if (reqHost !== APP_HOST) {
        const migration = configuredHostMigration();
        if (legacyRecoveryPageAllowed(migration, reqHost, pathname, request.method)) return NextResponse.next();
        if (usesLegacyHostname(migration, reqHost) && (!isLegacyHost(migration, reqHost) || !["GET", "HEAD"].includes(request.method))) {
          return new NextResponse(null, { status: 409, headers: { "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } });
        }
        if (isLegacyHost(migration, reqHost) && isBillingReturnPath(pathname)) {
          // Provider credentials belong to the original transaction origin, including after expiry.
          const response = NextResponse.redirect(`${APP_BASE}/${pathname.split("/")[1]}/billing/checkout/fail`);
          response.headers.set("Cache-Control", "no-store");
          response.headers.set("Referrer-Policy", "no-referrer");
          return response;
        }
        return NextResponse.redirect(
          `${APP_BASE}${pathname}${request.nextUrl.search}`,
        );
      }
    } else if (!ALLOW_SINGLE_HOST_DEV) {
      // fail-closed: APP_HOST도, 명시적 단일 호스트 opt-in도 없으면 앱 세그먼트를 차단한다.
      return new NextResponse(null, { status: 404 });
    }
  }

  return NextResponse.next();
}

export const config = {
  // _next 내부 경로, api, 확장자 있는 파일(정적 자산)은 제외.
  matcher: ["/((?!_next|api|.*\\.).*)"],
};
