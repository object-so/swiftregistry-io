import { getDictionary } from "@/lib/i18n";
import { Header } from "@/components/Header";
import { Footer } from "@/components/Footer";

/// 공개 크롬(마케팅/문서/대시보드 — #230 전까지 대시보드도 이 그룹) — 전역 Header/Footer.
export default async function PublicLayout({
  children,
  params,
}: {
  children: React.ReactNode;
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const dict = getDictionary(locale);

  return (
    <>
      <Header locale={locale} dict={dict} />
      <div className="sr-public-content min-w-0 flex-1">{children}</div>
      <Footer dict={dict} locale={locale} />
    </>
  );
}
