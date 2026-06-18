import { NextRequest, NextResponse } from "next/server";
import { locales, defaultLocale } from "@/lib/i18n";

/// locale 접두가 없는 경로를 기본 locale(ko)로 redirect 한다. 정적 자산/내부 경로/api 는 통과.
export function middleware(request: NextRequest) {
  const { pathname } = request.nextUrl;

  const hasLocale = locales.some(
    (l) => pathname === `/${l}` || pathname.startsWith(`/${l}/`),
  );
  if (hasLocale) return;

  const url = request.nextUrl.clone();
  url.pathname = `/${defaultLocale}${pathname === "/" ? "" : pathname}`;
  return NextResponse.redirect(url);
}

export const config = {
  // _next 내부 경로, api, 확장자 있는 파일(정적 자산)은 제외.
  matcher: ["/((?!_next|api|.*\\.).*)"],
};
