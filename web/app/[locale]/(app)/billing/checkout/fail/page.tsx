import Link from "next/link";
import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { getDictionary } from "@/lib/i18n";

export default async function FailPage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const t = getDictionary(locale).billing;
  return <><h1 className="text-2xl font-extrabold text-ink">{t.title}</h1><p role="alert" className="mt-5">{t.failed}</p><Link className="mt-5 block text-accent-ink underline" href={`/${locale}/billing`}>{t.title}</Link></>;
}
