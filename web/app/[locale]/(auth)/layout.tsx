import { getDictionary } from "@/lib/i18n";
import { MinimalHeader } from "@/components/MinimalHeader";

/// 인증/온보딩 셸(#235, 디자인 `chromeMinimal`) — 공개 Header/Footer 대신 미니멀 톱바만.
export default async function AuthLayout({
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
      <MinimalHeader locale={locale} dict={dict} />
      <div className="flex-1">{children}</div>
    </>
  );
}
