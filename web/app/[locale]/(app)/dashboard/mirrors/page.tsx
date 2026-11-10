import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { mockMirrors, mockMirrorMappings, mockMirrorReport } from "@/lib/api/mock";
import { getSessionUser } from "@/lib/auth/session";
import { Card } from "@/components/Card";
import { Badge, type BadgeStatus } from "@/components/Badge";
import { CodeBlock } from "@/components/CodeBlock";
import { getMyOrgs } from "@/lib/api/orgs";
import { organizationForPage, type OrganizationQuery } from "@/lib/auth/organization";

type DepStatus = components["schemas"]["MirrorReportItem"]["status"];

// #72 DependencyMirrorStatus → 배지 상태. 색만이 아니라 텍스트 라벨로도 상태를 전달한다(WCAG 1.4.1).
const STATUS_BADGE: Record<DepStatus, BadgeStatus> = {
  resolved: "success",
  registry_miss: "error",
  // #72: not_public = 공개 소스 호스트가 아님(GitHub 무접근 OK) = 정상 상태(위반 아님) → 비경보 info.
  not_public: "info",
};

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
  const report = mockMirrorReport;

  // SwiftPM mirrors.json — 붙여넣기 가능하도록 프롬프트 없이 저장소별 매핑에서 생성한다.
  const mirrorsJson = JSON.stringify(
    {
      object: mockMirrorMappings.map((mp) => ({
        original: mp.original,
        mirror: mp.mirror,
      })),
      version: 1,
    },
    null,
    2,
  );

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

      <p role="status" className="mt-4 rounded-lg border border-line bg-surface p-4 text-sm text-ink-2">{m.sampleNote}</p>

      {/* (a) Mirror pass/fail 리포트 — no-github-required 진단(#77) */}
      <section className="mt-8" aria-labelledby="mir-report-h">
        <h2 id="mir-report-h" className="text-sm font-semibold text-ink-2">
          {m.report.heading}
        </h2>

        {/* 종합 PASS/FAIL — 색 + 텍스트 라벨 + 아이콘(색만으로 상태를 전달하지 않는다). */}
        <Card className="mt-3 flex flex-wrap items-center justify-between gap-3">
          <span className="flex items-center gap-2">
            <span
              aria-hidden="true"
              className={report.pass ? "text-success" : "text-error"}
            >
              {report.pass ? "✓" : "✕"}
            </span>
            <span
              className={`text-md font-bold ${report.pass ? "text-success" : "text-error"}`}
            >
              {report.pass ? m.report.pass : m.report.fail}
            </span>
            <span className="text-sm text-ink-2">
              {/* pass=false는 violation(미러 필요) 또는 invalidURL(검증 불가) 둘 다 원인 → count로 구분. */}
              {report.pass
                ? m.report.passSummary
                : report.violationCount > 0
                  ? m.report.failSummary
                  : m.report.failInvalidSummary}
            </span>
          </span>
          <span className="text-sm font-semibold text-ink-2">
            {m.report.violations.replace("{count}", String(report.violationCount))}
          </span>
        </Card>

        {/* 검사 범위를 정직하게 명시한다(원격 소스 컨트롤 의존 + 공개 소스 호스트만). */}
        <p className="mt-3 text-xs text-ink-3">{m.report.scopeNote}</p>

        <ul className="mt-3 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {report.dependencies.map((d) => (
            <li
              key={d.repositoryURL}
              className="flex items-center justify-between gap-3 px-5 py-3"
            >
              <span className="min-w-0 truncate font-mono text-xs text-ink">
                {d.repositoryURL}
                {d.resolvedScope ? (
                  <span className="text-ink-3">
                    {" → "}
                    {d.resolvedScope}.{d.resolvedName}
                  </span>
                ) : null}
              </span>
              <Badge status={STATUS_BADGE[d.status]} className="shrink-0">
                {m.report.status[d.status]}
              </Badge>
            </li>
          ))}
        </ul>

        {report.invalidURLs.length > 0 ? (
          <div className="mt-4">
            <h3 className="text-sm font-semibold text-ink-2">
              {m.report.invalidHeading}
            </h3>
            <p className="mt-1 text-xs text-ink-3">{m.report.invalidNote}</p>
            <ul className="mt-2 flex flex-col gap-1">
              {report.invalidURLs.map((u) => (
                <li key={u} className="break-all font-mono text-xs text-error">
                  {u}
                </li>
              ))}
            </ul>
          </div>
        ) : null}
      </section>

      {/* (b) 미러 프로필(엔드포인트) + 저장소별 매핑 + mirrors.json */}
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
        <ul className="mt-2 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {mockMirrors.map((x) => (
            <li
              key={x.id}
              className="flex items-center gap-3 px-5 py-3 font-mono text-xs"
            >
              <span className="min-w-0 flex-1 truncate text-ink">
                {x.name}
              </span>
              <span className="min-w-0 flex-1 truncate text-ink-2">
                {x.upstreamURL}
              </span>
              <Badge
                status={x.kind === "git" ? "info" : "neutral"}
                className="shrink-0"
              >
                {m.kind[x.kind]}
              </Badge>
            </li>
          ))}
        </ul>

        {/* 2. 저장소별 원본→미러 매핑(mirrors.json이 담는 내용) */}
        <h3 className="mt-6 text-sm font-semibold text-ink-2">
          {m.mappingsHeading}
        </h3>
        <ul className="mt-2 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {mockMirrorMappings.map((mp) => (
            <li
              key={mp.original}
              className="flex items-center gap-3 px-5 py-3 font-mono text-xs"
            >
              <span className="min-w-0 flex-1 truncate text-ink-3">
                {mp.original}
              </span>
              <span aria-hidden="true" className="text-accent-ink">
                →
              </span>
              <span className="min-w-0 flex-1 truncate text-ink">
                {mp.mirror}
              </span>
            </li>
          ))}
        </ul>

        {/* 3. mirrors.json — 저장소별 매핑에서 생성 */}
        <h3 className="mt-6 text-sm font-semibold text-ink">{m.jsonHeading}</h3>
        <p className="mt-1 font-mono text-2xs text-ink-3">{m.jsonPath}</p>
        {/* SwiftPM은 original을 정확한 URL 스펠링(https/.git/SSH)으로 매칭 — 열거 대신 요구를 명시. */}
        <p className="mt-2 text-xs text-ink-3">{m.exactMatchNote}</p>
        <CodeBlock
          code={mirrorsJson}
          language="json"
          copyLabel={t.codeBlock.copy}
          copiedLabel={t.codeBlock.copied}
          failedLabel={t.codeBlock.failed}
          regionLabel={t.codeBlock.region}
          className="mt-2"
        />
      </section>
    </>
  );
}
