import { operatorOverview } from "@/lib/auth/operator-overview";
import { getDictionary } from "@/lib/i18n";
import { OperatorIdentity } from "@/components/OperatorIdentity";

export default async function OperatorPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const overview = await operatorOverview(locale);
  return <OperatorIdentity overview={overview} key={locale} locale={locale} labels={getDictionary(locale).operatorAuth} />;
}
