import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs } from "@/lib/api/orgs";
import { OnboardingFlow } from "@/components/OnboardingFlow";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  return { title: `${getDictionary(locale).onboarding.onbWelcomeTitle} — Swift Registry` };
}

export default async function OnboardingPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const organizations = await getMyOrgs(locale);
  return <OnboardingFlow locale={locale} organizations={organizations} />;
}
