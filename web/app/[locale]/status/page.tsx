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
  const bannerText =
    s.overall === "operational"
      ? t.status.allOk
      : s.overall === "degraded"
        ? t.status.degraded
        : t.status.down;

  return (
    <main className="mx-auto max-w-4xl px-6 py-16 sm:py-20">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h1 className="text-3xl font-extrabold tracking-tight text-ink">
          {t.status.title}
        </h1>
        <a
          href="#"
          className="rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
        >
          {t.status.subscribe}
        </a>
      </div>

      {/* 종합 상태 배너 */}
      <div className="mt-8 flex items-center justify-between gap-4 rounded-lg border border-line bg-surface px-5 py-4">
        <span className="flex items-center gap-3">
          <Badge status={BADGE_STATUS[s.overall]}>
            {t.status.level[s.overall]}
          </Badge>
          <span className="text-md font-semibold text-ink">{bannerText}</span>
        </span>
        <span className="text-md font-bold tabular-nums text-success">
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
          aria-label={`${t.status.uptime90}: ${s.uptime90d}`}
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
            key={c.name}
            className="flex items-center justify-between px-5 py-4"
          >
            <span className="text-sm text-ink">{c.name}</span>
            <Badge status={BADGE_STATUS[c.status]}>
              {t.status.level[c.status]}
            </Badge>
          </li>
        ))}
      </ul>
    </main>
  );
}
