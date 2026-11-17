import { getDictionary } from "@/lib/i18n";
import { OperatorIdentity } from "@/components/OperatorIdentity";

export default async function OperatorPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  return <OperatorIdentity key={locale} locale={locale} labels={getDictionary(locale).operatorAuth} />;
}
