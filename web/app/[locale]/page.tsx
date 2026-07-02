import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { appHref } from "@/lib/urls";
import { Card } from "@/components/Card";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: t.wordmark, description: t.tagline };
}

export default async function LandingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main>
      {/* 히어로 — 다크 캔버스 + 우상단 오렌지 라디얼 글로우(home2.png 톤). 장식이므로 aria-hidden. */}
      <section className="relative overflow-hidden">
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 bg-[radial-gradient(ellipse_60%_50%_at_75%_15%,rgba(240,81,56,0.14),transparent_65%)]"
        />
        <div className="relative mx-auto flex max-w-6xl flex-col gap-7 px-6 py-24 sm:py-32">
          <span className="text-2xs font-semibold uppercase tracking-wider text-accent-ink">
            {t.hero.eyebrow}
          </span>
          <h1 className="max-w-3xl text-5xl font-extrabold leading-none tracking-tighter text-ink sm:text-6xl">
            {t.wordmark}
            <span className="text-accent">.</span>
          </h1>
          <p className="max-w-2xl text-xl leading-snug text-ink">{t.tagline}</p>
          <p className="max-w-2xl text-md leading-relaxed text-ink-2">
            {t.description}
          </p>
          <div className="mt-2 flex flex-wrap gap-3">
            <a
              href={appHref(`/${locale}/signup`)}
              className="rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
            >
              {t.hero.primary}
            </a>
            <Link
              href={`/${locale}/docs/quickstart`}
              className="rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
            >
              {t.hero.secondary}
            </Link>
          </div>
        </div>
      </section>

      {/* 가치 제안 — 1px 보더 카드 3종 */}
      <section className="mx-auto max-w-6xl px-6 pb-24">
        <div className="grid gap-4 sm:grid-cols-3">
          {t.home.features.map((feature) => (
            <Card key={feature.title}>
              <h2 className="text-md font-bold tracking-snug text-ink">
                {feature.title}
              </h2>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">
                {feature.body}
              </p>
            </Card>
          ))}
        </div>
      </section>
    </main>
  );
}
