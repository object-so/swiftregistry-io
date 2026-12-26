import { releaseData } from "@/lib/api/initial-signing";
import { notFound, redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";
import { getDictionary } from "@/lib/i18n";
import { ReleaseSignature } from "@/components/ReleaseSignature";
import { getMyOrgs } from "@/lib/api/orgs";
import { selectedOrganization, type OrganizationQuery } from "@/lib/auth/organization";
export default async function Page({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string; org: string; scope: string; name: string }>;
  searchParams: Promise<{ version?: string | string[]; org?: OrganizationQuery }>;
}) {
  const { locale, org, scope, name } = await params;
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const { version, org: query } = await searchParams;
  const orgs = await getMyOrgs(locale);
  const selected = selectedOrganization(orgs, org);
  if (!selected) notFound();
  if (query !== undefined && selectedOrganization(orgs, query)?.id !== selected.id) notFound();
  if (version !== undefined && typeof version !== "string") notFound();
  // 버전 없이는 조회할 릴리스가 없다 — 빈 경로로 질의하지 않고 서명 개요로 돌려보낸다.
  if (!version?.trim()) redirect(`/${locale}/dashboard/signing?org=${encodeURIComponent(selected.id)}`);
  if (query !== selected.id || org !== selected.id) redirect(`/${locale}/dashboard/signing/releases/${encodeURIComponent(selected.id)}/${encodeURIComponent(scope)}/${encodeURIComponent(name)}?org=${encodeURIComponent(selected.id)}&version=${encodeURIComponent(version)}`);
  const initial = await releaseData(locale, selected, scope, name, version);
  const t = getDictionary(locale).signingUI;
  return (
    <>
      <h1 className="text-2xl font-extrabold text-ink">{t.release}</h1>
      <p className="mt-2 break-all text-ink-2">
        {scope}.{name}@{version}
      </p>
      <ReleaseSignature
        initial={initial}
        key={`${selected.id}/${scope}/${name}/${version}`}
        locale={locale}
        org={selected.id}
        scope={scope}
        name={name}
        version={version}
        labels={t}
      />
    </>
  );
}
