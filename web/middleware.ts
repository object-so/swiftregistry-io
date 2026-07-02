import { NextRequest, NextResponse } from "next/server";
import { locales, defaultLocale } from "@/lib/i18n";

// 인증 대시보드 세그먼트 — app 호스트(app.swiftregistry.io)에서만 노출한다. 공개 호스트로 직접 접근하면
// private mock 데이터가 새지 않도록 app 호스트로 redirect 한다(호스트 분리, web/README).
const APP_SEGMENTS = new Set([
  "dashboard",
  "tokens",
  "billing",
  "login",
  "signup",
]);

const APP_BASE = (process.env.NEXT_PUBLIC_APP_BASE_URL ?? "").replace(/\/+$/, "");
const APP_HOST = (() => {
  try {
    return APP_BASE ? new URL(APP_BASE).host : "";
  } catch {
    return "";
  }
})();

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

  // /{locale}/{segment}/... 에서 segment가 앱 전용인데 요청 호스트가 app 호스트가 아니면 app 호스트로 보낸다.
  // APP_HOST 미설정(단일 호스트 로컬 개발)이면 게이팅하지 않는다.
  const segment = pathname.split("/")[2];
  if (APP_HOST && segment && APP_SEGMENTS.has(segment)) {
    const reqHost = request.headers.get("host");
    if (reqHost && reqHost !== APP_HOST) {
      return NextResponse.redirect(
        `${APP_BASE}${pathname}${request.nextUrl.search}`,
      );
    }
  }

  return NextResponse.next();
}

export const config = {
  // _next 내부 경로, api, 확장자 있는 파일(정적 자산)은 제외.
  matcher: ["/((?!_next|api|.*\\.).*)"],
};
