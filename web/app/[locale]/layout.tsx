import type { Metadata } from "next";
import { notFound } from "next/navigation";
import "../globals.css";
import { locales, isLocale } from "@/lib/i18n";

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
    <html lang={locale}>
      <body>{children}</body>
    </html>
  );
}
