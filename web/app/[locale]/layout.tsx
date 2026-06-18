import type { Metadata } from "next";
import "../globals.css";
import { locales } from "@/lib/i18n";

export const metadata: Metadata = {
  title: "Swift Registry",
  description:
    "Build Swift packages without slow Git clones or direct GitHub access.",
};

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
  return (
    <html lang={locale}>
      <body>{children}</body>
    </html>
  );
}
