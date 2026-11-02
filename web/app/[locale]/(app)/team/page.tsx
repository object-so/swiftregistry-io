import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMembersForOrg, getMyOrgs } from "@/lib/api/orgs";
import { getSessionUser } from "@/lib/auth/session";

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
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).team;
  // 클라이언트 네비게이션에서는 (app)/layout.tsx 가드가 재실행되지 않으므로 페이지가 재확인한다(#230 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  // 멤버 이메일은 owner 전용(#289) — audit/tokens와 같은 slug 정렬로 결정적으로 조직을 고른다.
  const orgs = await getMyOrgs();
  const ownerOrg =
    orgs
      .filter((o) => o.role === "owner")
      .sort((a, b) => a.slug.localeCompare(b.slug))[0] ?? null;
  const members = ownerOrg ? await getMembersForOrg(ownerOrg.id) : [];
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
              <table className="w-full overflow-hidden rounded-lg border border-line bg-surface text-left text-sm">
                <thead className="border-b border-line text-xs text-ink-3">
                  <tr>
                    <th scope="col" className="px-5 py-2 font-semibold">{t.name}</th>
                    <th scope="col" className="px-5 py-2 font-semibold">{t.email}</th>
                    <th scope="col" className="px-5 py-2 font-semibold">{t.role}</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-line">
                  {members.map((m) => (
                    <tr key={m.userID}>
                      <td className="px-5 py-3 text-ink">{m.name}</td>
                      <td className="px-5 py-3 font-mono text-ink-2">{m.email}</td>
                      <td className="px-5 py-3 text-ink-2">{roles[m.role] ?? m.role}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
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
