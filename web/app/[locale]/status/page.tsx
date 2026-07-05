import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import type { StatusLevel } from "@/lib/api/mock";
import { mockStatus } from "@/lib/api/mock";
import { Badge, type BadgeStatus } from "@/components/Badge";
import { Card } from "@/components/Card";

const BADGE_STATUS: Record<StatusLevel, BadgeStatus> = {
  operational: "success",
  degraded: "warning",
  down: "error",
};

const BAR_CLASS: Record<StatusLevel, string> = {
  operational: "bg-success",
  degraded: "bg-warning",
  down: "bg-error",
};

// 종합 상태 배너 배경 — 색은 강조일 뿐, 상태는 배너 문구로도 전달한다(WCAG 1.4.1).
const BANNER_STYLE: Record<StatusLevel, string> = {
  operational: "border-success/30 bg-success/10",
  degraded: "border-warning/30 bg-warning/10",
  down: "border-error/30 bg-error/10",
};

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.status.title} — Swift Registry`, description: t.status.allOk };
}

export default async function StatusPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const s = mockStatus;
  // 바 상태를 색 이외 수단으로도 제공한다(WCAG 1.4.1) — aria-label에 일수 요약을 넣는다.
  const counts = s.history.reduce(
    (acc, level) => ({ ...acc, [level]: acc[level] + 1 }),
    { operational: 0, degraded: 0, down: 0 } as Record<StatusLevel, number>,
  );
  const barLabel = t.status.barSummary
    .replace("{uptime}", s.uptime90d)
    .replace("{op}", String(counts.operational))
    .replace("{deg}", String(counts.degraded))
    .replace("{down}", String(counts.down));
  const bannerText =
    s.overall === "operational"
      ? t.status.allOk
      : s.overall === "degraded"
        ? t.status.degraded
        : t.status.down;
  // 과거 인시던트 요약은 가동률 바와 동일한 history에서 파생한다(가공 인시던트 서사 없이,
  // 저하/장애 일수만 정직하게 표기 — 바와 정합). 전부 정상일 때만 "인시던트 없음".
  const hadIncidents = counts.degraded + counts.down > 0;
  const incidentText = hadIncidents
    ? t.status.incidentSummary
        .replace("{deg}", String(counts.degraded))
        .replace("{down}", String(counts.down))
    : t.status.noIncidents;

  return (
    <main className="mx-auto max-w-4xl px-6 py-16 sm:py-20">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h1 className="text-3xl font-extrabold tracking-tight text-ink">
          {t.status.title}
        </h1>
        {/* 전용 구독 플로우 전까지 업데이트가 실제 게시되는 저장소 릴리스로 보낸다(무동작 href="#" 대신). */}
        <a
          href="https://github.com/jaemyeong/swiftregistry-io/releases"
          className="rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
        >
          {t.status.subscribe}
        </a>
      </div>

      {/* 종합 상태 배너 — 상태는 배너 문구(bannerText)로 전달하고, 점은 색 강조(aria-hidden). */}
      <div
        className={`mt-8 flex items-center justify-between gap-4 rounded-xl border px-5 py-4 ${BANNER_STYLE[s.overall]}`}
      >
        <span className="flex items-center gap-3">
          <span
            aria-hidden="true"
            className={`h-3 w-3 shrink-0 rounded-full ${BAR_CLASS[s.overall]} ${
              s.overall === "operational" ? "motion-safe:animate-pulse" : ""
            }`}
          />
          <span className="text-md font-semibold text-ink">{bannerText}</span>
        </span>
        <span className="font-mono text-md font-bold tabular-nums text-success">
          {s.uptime90d}
        </span>
      </div>

      {/* 90일 가동률 바 */}
      <Card className="mt-4">
        <div className="flex items-center justify-between">
          <h2 className="text-sm font-semibold text-ink">
            {t.status.uptime90}
          </h2>
          <span className="text-sm tabular-nums text-ink-3">{s.uptime90d}</span>
        </div>
        <div
          className="mt-4 flex h-9 items-stretch gap-[2px]"
          role="img"
          aria-label={`${t.status.uptime90}: ${barLabel}`}
        >
          {s.history.map((level, i) => (
            <span
              key={i}
              title={t.status.level[level]}
              className={`flex-1 rounded-sm ${BAR_CLASS[level]}`}
            />
          ))}
        </div>
        <div className="mt-2 flex justify-between text-2xs text-ink-3">
          <span>{t.status.ago90}</span>
          <span>{t.status.today}</span>
        </div>
      </Card>

      {/* 구성 요소별 상태 */}
      <h2 className="mt-10 text-sm font-semibold text-ink-2">
        {t.status.components}
      </h2>
      <ul className="mt-3 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
        {s.components.map((c) => (
          <li
            key={c.key}
            className="flex items-center justify-between px-5 py-4"
          >
            <span className="text-sm text-ink">
              {t.status.componentNames[c.key]}
            </span>
            <Badge status={BADGE_STATUS[c.status]}>
              {t.status.level[c.status]}
            </Badge>
          </li>
        ))}
      </ul>

      {/* 과거 인시던트 — 모니터링 백엔드 연동(#222) 전까지 실제 인시던트가 없으므로 정직한 빈 상태.
          가공 인시던트/무동작 링크(디자인의 clickable 인시던트→incidentDetail은 미존재 라우트)를 만들지 않는다. */}
      <h2 className="mt-10 text-sm font-semibold text-ink-2">
        {t.status.pastIncidents}
      </h2>
      <div className="mt-3 flex items-center gap-3 rounded-lg border border-line bg-surface px-5 py-4">
        <span
          aria-hidden="true"
          className={`h-2.5 w-2.5 shrink-0 rounded-full ${
            hadIncidents ? "bg-warning" : "bg-success"
          }`}
        />
        <span className="text-sm text-ink-2">{incidentText}</span>
      </div>
    </main>
  );
}
