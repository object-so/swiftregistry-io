import { getDictionary } from "@/lib/i18n";
import { OperatorEnrollment } from "@/components/OperatorEnrollment";

export default async function OperatorInvitationPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params, dict = getDictionary(locale);
  return <OperatorEnrollment key={locale} locale={locale} labels={dict.operatorAuth} />;
}
