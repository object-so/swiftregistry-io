import { getDictionary } from "@/lib/i18n";
import { OperatorLogin } from "@/components/OperatorLogin";

export default async function OperatorLoginPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params, dict = getDictionary(locale);
  return <OperatorLogin key={locale} locale={locale} labels={dict.operatorAuth} />;
}
