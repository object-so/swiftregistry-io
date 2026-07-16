import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getMyOrgs } from "@/lib/api/orgs";
import { getAuditEventsForOrg } from "@/lib/api/audit";
import { getSessionUser } from "@/lib/auth/session";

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
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).audit;
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다 — 세션 만료 후
  // 사이드바로 이 페이지에 진입해도 안전하도록 페이지 자신도 재확인한다(#230 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  // 감사 로그는 owner 전용(#277/#285와 동일 이유) — 여러 조직을 소유해도 slug 정렬로 결정적 선택.
  const orgs = await getMyOrgs();
  const ownerOrg =
    orgs
      .filter((o) => o.role === "owner")
      .sort((a, b) => a.slug.localeCompare(b.slug))[0] ?? null;
  const events = ownerOrg ? await getAuditEventsForOrg(ownerOrg.id) : [];
  const actionLabels = t.action as Record<string, string | undefined>;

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
                  <li key={e.id} className="flex flex-wrap items-start gap-3 px-5 py-3">
                    <div className="min-w-0 flex-1">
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
