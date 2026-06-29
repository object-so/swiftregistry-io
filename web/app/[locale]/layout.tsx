import type { Metadata } from "next";
import { notFound } from "next/navigation";
import "../globals.css";
import { locales, isLocale, getDictionary } from "@/lib/i18n";
import { Header } from "@/components/Header";
import { Footer } from "@/components/Footer";

export const metadata: Metadata = {
  title: "Swift Registry",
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
  const dict = getDictionary(locale);

  return (
    <html lang={locale} data-theme="dark" suppressHydrationWarning>
      <body className="flex min-h-screen flex-col">
        <script dangerouslySetInnerHTML={{ __html: THEME_INIT }} />
        <Header locale={locale} dict={dict} />
        <div className="flex-1">{children}</div>
        <Footer dict={dict} />
      </body>
    </html>
  );
}
