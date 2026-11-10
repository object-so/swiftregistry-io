import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { AUDIT_PER_PAGE, getAuditEventsForOrg } from "@/lib/api/audit";
import { getSessionUser } from "@/lib/auth/session";
import { ownerOrganizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.audit.title} — Swift Registry`, description: t.audit.sub };
}

export default async function AuditPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ page?: string; org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).audit;
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다 — 세션 만료 후
  // 사이드바로 이 페이지에 진입해도 안전하도록 페이지 자신도 재확인한다(#230 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  // 서버 GET /api/orgs/:id/audit는 page/perPage를 지원한다 — 명시 전달하지 않으면 최신 첫
  // 페이지(50건)에 갇혀 그보다 오래된 이벤트를 조회할 방법이 없다(Codex #288 지적).
  const rawPage = Number((await searchParams).page);
  const page = Number.isInteger(rawPage) && rawPage > 0 ? rawPage : 1;

  const orgs = await getMyOrgs(locale);
  const ownerOrg = ownerOrganizationForPage(orgs, (await searchParams).org, locale, "audit");
  const events = ownerOrg ? await getAuditEventsForOrg(ownerOrg.id, locale, page) : [];
  const actionLabels = t.action as Record<string, string | undefined>;
  const hasNextPage = events.length === AUDIT_PER_PAGE;

  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {t.title}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{t.sub}</p>

      <div className="mt-6">
        {ownerOrg ? (
          <>
            <p className="mb-4 text-xs text-ink-3">
              {t.orgLabel}: <span className="font-semibold text-ink-2">{ownerOrg.name}</span>
            </p>
            {events.length === 0 ? (
              <p className="text-sm text-ink-3">{t.empty}</p>
            ) : (
              <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
                {events.map((e) => (
                  <li key={e.id} className="flex flex-col gap-2 px-5 py-3 sm:flex-row sm:items-start sm:gap-3">
                    <div className="min-w-0 flex-1 [overflow-wrap:anywhere]">
                      <p className="text-sm text-ink">
                        <span className="font-semibold">{e.actorLabel ?? "—"}</span>{" "}
                        {actionLabels[e.action] ?? e.action}{" "}
                        <span className="font-mono text-ink-2">{e.subject}</span>
                      </p>
                      {e.detail ? (
                        <p className="mt-1 font-mono text-2xs text-ink-3">{e.detail}</p>
                      ) : null}
                    </div>
                    {e.createdAt ? (
                      <span className="shrink-0 whitespace-nowrap font-mono text-xs text-ink-3">
                        {new Date(e.createdAt).toLocaleString(locale, { timeZone: "UTC" })}
                      </span>
                    ) : null}
                  </li>
                ))}
              </ul>
            )}
            {page > 1 || hasNextPage ? (
              <div className="mt-4 flex items-center justify-between gap-3">
                {page > 1 ? (
                  <Link
                    href={`/${locale}/audit?org=${ownerOrg.id}&page=${page - 1}`}
                    className="text-sm font-semibold text-accent-ink hover:underline"
                  >
                    ← {t.prevPage}
                  </Link>
                ) : (
                  <span />
                )}
                {hasNextPage ? (
                  <Link
                    href={`/${locale}/audit?org=${ownerOrg.id}&page=${page + 1}`}
                    className="text-sm font-semibold text-accent-ink hover:underline"
                  >
                    {t.nextPage} →
                  </Link>
                ) : null}
              </div>
            ) : null}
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
