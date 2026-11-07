import type { Metadata } from "next";
import { notFound } from "next/navigation";
import "../globals.css";
import { HERO_MOTION_INIT } from "@/lib/hero-motion";
import { locales, isLocale } from "@/lib/i18n";

export const metadata: Metadata = {
  title: "Swift Registry",
  icons: { icon: "/brand/swift-registry-symbol.png", apple: "/brand/swift-registry-symbol.png" },
  description:
    "Build Swift packages without slow Git clones or direct GitHub access.",
};

// generateStaticParams가 만든 locale(ko/en/ja) 외의 경로는 404 (잘못된 locale로 200 렌더 방지).
export const dynamicParams = false;

export function generateStaticParams() {
  return locales.map((locale) => ({ locale }));
}

// FOUC 방지: 첫 페인트 전에 저장된/시스템 테마를 html[data-theme]에 동기 적용한다.
// 서버 기본은 dark이므로 dark 사용자는 깜빡임이 없고, light 선택 사용자만 즉시 보정된다.
const THEME_INIT = `(function(){try{var t=localStorage.getItem('theme');if(t!=='light'&&t!=='dark'){t=window.matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';}document.documentElement.setAttribute('data-theme',t);}catch(e){document.documentElement.setAttribute('data-theme','dark');}})();`;

/// 공개 크롬(Header/Footer)과 인증 셸(미니멀 톱바)이 서로 다르므로(#235), 그 선택은
/// `(public)`/`(auth)` 라우트 그룹의 하위 layout이 맡는다 — 여기는 html/body/테마 초기화만.
export default async function LocaleLayout({
  children,
  params,
}: {
  children: React.ReactNode;
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  if (!isLocale(locale)) {
    notFound();
  }

  return (
    <html lang={locale} data-theme="dark" suppressHydrationWarning>
      <body className="flex min-h-screen flex-col">
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT + HERO_MOTION_INIT }} />
        {children}
      </body>
    </html>
  );
}
