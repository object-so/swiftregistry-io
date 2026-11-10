import { TeamInvitations } from "@/components/TeamInvitations";
import { authenticatedGet } from "@/lib/auth/session";
import type { Invitation } from "@/lib/api/account";
import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMembersForOrg, getMyOrgs } from "@/lib/api/orgs";
import { getSessionUser } from "@/lib/auth/session";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.team.title} — Swift Registry`, description: t.team.sub };
}

export default async function TeamPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).team;
  // 클라이언트 네비게이션에서는 (app)/layout.tsx 가드가 재실행되지 않으므로 페이지가 재확인한다(#230 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  const orgs = await getMyOrgs(locale);
  const ownerOrg = ownerOrganizationForPage(orgs, (await searchParams).org, locale, "team");
  const [members, invitations] = ownerOrg ? await Promise.all([
    getMembersForOrg(ownerOrg.id, locale),
    authenticatedGet(`/api/orgs/${ownerOrg.id}/invitations`).then(async response => {
      if (!response?.ok) throw new Error("Invitation list unavailable");
      return await response.json() as Invitation[];
    }),
  ]) : [[], []];
  const roles = t.roles as Record<string, string | undefined>;

  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">{t.title}</h1>
      <p className="mt-2 text-sm text-ink-2">{t.sub}</p>

      <div className="mt-6">
        {ownerOrg ? (
          <>
            <p className="mb-4 text-xs text-ink-3">
              {t.orgLabel}: <span className="font-semibold text-ink-2">{ownerOrg.name}</span>
            </p>
            {members.length === 0 ? (
              <p className="text-sm text-ink-3">{t.empty}</p>
            ) : (
              <ul className="overflow-hidden rounded-2xl border border-line bg-surface divide-y divide-line">
                {members.map(m => <li key={m.userID} className="flex items-center gap-3 px-5 py-4 text-sm">
                  <span aria-hidden="true" className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-accent font-bold text-white">{m.name.slice(0, 1).toUpperCase()}</span>
                  <span className="min-w-0 flex-1"><span className="block font-semibold text-ink">{m.name}</span><span className="block break-all font-mono text-xs text-ink-3">{m.email}</span></span>
                  <span className="rounded-full bg-elevated px-3 py-1 text-xs font-semibold text-ink-2">{roles[m.role] ?? m.role}</span>
                </li>)}
              </ul>
            )}
            <TeamInvitations key={ownerOrg.id} locale={locale} orgID={ownerOrg.id} initial={invitations} labels={t} />
          </>
        ) : (
          <p className="text-sm text-ink-3">
            {t.noOrg}{" "}
            <Link
              href={`/${locale}/dashboard/new`}
              className="font-semibold text-accent-ink hover:underline"
            >
              {t.noOrgLink} →
            </Link>
          </p>
        )}
      </div>
    </>
  );
}
