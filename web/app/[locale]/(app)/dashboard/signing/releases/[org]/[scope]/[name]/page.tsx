import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { getDictionary } from "@/lib/i18n";
import { ReleaseSignature } from "@/components/ReleaseSignature";
export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; org: string; scope: string; name: string }>;
  searchParams: Promise<{ version?: string }>;
}) {
  const { locale, org, scope, name } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const { version } = await searchParams;
  // 버전 없이는 조회할 릴리스가 없다 — 빈 경로로 질의하지 않고 서명 개요로 돌려보낸다.
  if (!version?.trim()) redirect(`/${locale}/dashboard/signing?org=${encodeURIComponent(org)}`);
  const t = getDictionary(locale).signingUI;
  return (
    <>
      <h1 className="text-2xl font-extrabold text-ink">{t.release}</h1>
      <p className="mt-2 break-all text-ink-2">
        {scope}.{name}@{version}
      </p>
      <ReleaseSignature
        key={`${org}/${scope}/${name}/${version}`}
        locale={locale}
        org={org}
        scope={scope}
        name={name}
        version={version}
        labels={t}
      />
    </>
  );
}
