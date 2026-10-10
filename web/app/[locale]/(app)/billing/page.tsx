import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { mockMetrics } from "@/lib/api/mock";
import { getSessionUser } from "@/lib/auth/session";
import { publicHref } from "@/lib/urls";
import { Card } from "@/components/Card";
import { MetricCard } from "@/components/MetricCard";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.billing.title} — Swift Registry`, description: t.billing.sub };
}

export default async function BillingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다(Next.js가 유지되는
  // 공유 레이아웃을 리렌더하지 않음) — 최초 진입 후 세션이 만료된 채 사이드바로 이 페이지에
  // 진입해도 안전하도록 페이지 자신도 재확인한다(dashboard/page.tsx와 동일 패턴, Codex #287 지적).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);

  return (
    <>
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {t.billing.title}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{t.billing.sub}</p>

      <Card className="mt-6 flex flex-wrap items-center justify-between gap-4">
        <div>
          <p className="text-xs font-medium text-ink-2">{t.billing.plan}</p>
          <p className="mt-1 text-lg font-bold text-ink">{t.billing.cloudFree}</p>
        </div>
        {/* 영업 문의 페이지로 보낸다(예전의 저장소 이슈 링크는 비공개 저장소라 404였다). 이 화면은 app
            호스트에서 렌더되므로 공개 호스트의 절대 URL로 만든다 — 상대경로면 app 오리진에서 공개
            마케팅 페이지를 서빙하게 된다. */}
        <a
          href={publicHref(`/${locale}/contact-sales`)}
          className="rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
        >
          {t.billing.upgrade}
        </a>
      </Card>

      <p className="mt-4 rounded-lg border border-line bg-surface px-5 py-4 text-sm leading-relaxed text-ink-2">
        {t.billing.placeholder}
      </p>

      <h2 className="mt-10 text-sm font-semibold text-ink-2">
        {t.billing.usage}
      </h2>
      <div className="mt-3 grid gap-4 sm:grid-cols-3">
        {mockMetrics.map((m) => (
          <MetricCard key={m.key} label={t.dash.metrics[m.key]} value={m.value} />
        ))}
      </div>

      <p className="mt-8 text-sm">
        <Link
          href={`/${locale}/status`}
          className="font-semibold text-accent-ink hover:underline"
        >
          {t.billing.viewStatus} →
        </Link>
      </p>
    </>
  );
}
