import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { authenticatedGet, getSessionUser } from "@/lib/auth/session";
import { Badge } from "@/components/Badge";
import { MirrorReportPanel } from "@/components/MirrorReportPanel";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.mirrors.title} — Swift Registry`, description: t.mirrors.sub };
}

export default async function MirrorsPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ org?: OrganizationQuery }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다 — 세션 만료 후
  // 사이드바로 이 페이지에 진입해도 안전하도록 페이지 자신도 재확인한다(Codex #287 지적).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const m = t.mirrors;
  const selected = organizationForPage(await getMyOrgs(locale), (await searchParams).org, locale, "dashboard/mirrors");
  if (!selected) return <>
    <h1 className="text-2xl font-extrabold tracking-tight text-ink">{m.title}</h1>
    <p className="mt-4 text-sm text-ink-2">{t.dash.noMemberships}</p>
    <a href={`/${locale}/dashboard/new`} className="mt-3 inline-block text-sm font-semibold text-accent-ink underline">{t.dash.create.newTitle}</a>
  </>;
  const response = await authenticatedGet(`/api/orgs/${selected.id}/mirrors`).catch(() => undefined);
  if (response?.status === 401) redirect(`/${locale}/login`);
  const profiles: components["schemas"]["Mirror"][] | null = response?.ok ? await response.json().catch(() => null) : null;
  const validProfiles = Array.isArray(profiles) && profiles.every(profile => profile && profile.organizationID === selected.id
    && typeof profile.id === "string" && typeof profile.name === "string" && typeof profile.upstreamURL === "string"
    && (profile.kind === "git" || profile.kind === "registry"));
  return (
    <>
      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-2xl font-extrabold tracking-tight text-ink">
            {m.title}
          </h1>
          <p className="mt-2 text-sm text-ink-2">{m.sub}</p>
          <p className="mt-2 text-sm font-semibold text-ink">{selected.name}</p>
        </div>
        {/* GUI 생성 플로우는 아직 없다(현재 미러 구성은 CLI/mirrors.json). 백엔드는 #230 —
            죽은 액티브 컨트롤 대신 disabled로 '미제공'을 정직하게 표시한다. */}
        <button
          type="button"
          disabled
          aria-disabled="true"
          className="cursor-not-allowed rounded-lg bg-accent px-4 py-2 text-sm font-semibold text-on-accent opacity-50"
        >
          + {m.create}
        </button>
      </div>

      <MirrorReportPanel key={selected.id} locale={locale} organizationID={selected.id} />

      {/* 조직 미러 프로필 */}
      <section className="mt-10" aria-labelledby="mir-profiles-h">
        {/* URL 정규화 안내 배너 */}
        <div className="flex items-start gap-3 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3">
          <span aria-hidden="true" className="text-warning">
            ⚠
          </span>
          <div className="min-w-0">
            <p className="text-sm font-semibold text-ink">{m.normTitle}</p>
            <p className="mt-1 break-all font-mono text-xs leading-relaxed text-ink-2">
              {m.normExample}
            </p>
          </div>
        </div>

        {/* 1. 미러 프로필(엔드포인트) — name=프로필 라벨, upstreamURL=엔드포인트, kind=git/registry */}
        <h2 id="mir-profiles-h" className="mt-4 text-sm font-semibold text-ink-2">
          {m.profilesHeading}
        </h2>
        {!validProfiles ? <p role="alert" className="mt-2 text-sm text-error">
          {response?.status === 403 || response?.status === 404 ? m.live.denied : m.live.failed}
        </p> :
          profiles.length === 0 ? <p className="mt-2 text-sm text-ink-2">{m.live.empty}</p> :
          <ul className="mt-2 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {profiles.map((x) => (
            <li key={x.id}>
              <details className="px-5 py-3 text-sm">
                <summary className="cursor-pointer font-semibold text-ink">{x.name}</summary>
                <div className="mt-2 flex flex-wrap items-center gap-3">
                  <span className="break-all font-mono text-xs text-ink-2">{x.upstreamURL}</span>
                  <Badge status={x.kind === "git" ? "info" : "neutral"}>{m.kind[x.kind]}</Badge>
                </div>
              </details>
            </li>
          ))}
        </ul>}
      </section>
    </>
  );
}
