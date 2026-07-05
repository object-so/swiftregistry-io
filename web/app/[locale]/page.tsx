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

// eyebrow(모노 소형 라벨) — 섹션마다 재사용. 브랜드 오렌지는 텍스트로 쓰므로 accent-ink.
function Eyebrow({ children }: { children: React.ReactNode }) {
  return (
    <div className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
      {children}
    </div>
  );
}

export default async function LandingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const h = t.home;
  const problems = [
    { t: h.p1t, d: h.p1d },
    { t: h.p2t, d: h.p2d },
    { t: h.p3t, d: h.p3d },
  ];
  const solutions = [
    { n: "01", t: h.s1t, d: h.s1d },
    { n: "02", t: h.s2t, d: h.s2d },
    { n: "03", t: h.s3t, d: h.s3d },
    { n: "04", t: h.s4t, d: h.s4d },
  ];
  const steps = [
    { t: h.h1t, d: h.h1d },
    { t: h.h2t, d: h.h2d },
    { t: h.h3t, d: h.h3d },
  ];
  const secItems = [
    { t: h.sec1t, d: h.sec1d },
    { t: h.sec2t, d: h.sec2d },
    { t: h.sec3t, d: h.sec3d },
    { t: h.sec4t, d: h.sec4d },
  ];

  return (
    <main>
      {/* ---------- HERO ---------- */}
      <section className="relative overflow-hidden border-b border-line">
        {/* 우상단 오렌지 라디얼 글로우 — 장식이므로 aria-hidden. */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 bg-[radial-gradient(ellipse_60%_50%_at_78%_0%,rgba(240,81,56,0.14),transparent_65%)]"
        />
        <div className="relative mx-auto grid max-w-6xl items-center gap-12 px-6 py-20 sm:py-24 lg:grid-cols-2">
          <div>
            <span className="inline-flex items-center rounded-full border border-line bg-[rgba(240,81,56,0.10)] px-3 py-1 font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
              {h.eyebrow}
            </span>
            <h1 className="mt-5 max-w-xl text-4xl font-extrabold leading-none tracking-tighter text-ink sm:text-5xl">
              {h.title1}
              <br />
              <span className="text-accent-ink">{h.title2}</span>
            </h1>
            <p className="mt-5 max-w-xl text-md leading-relaxed text-ink-2">
              {h.sub}
            </p>
            <div className="mt-7 flex flex-wrap gap-3">
              <a
                href={appHref(`/${locale}/signup`)}
                className="rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
              >
                {h.ctaPrimary}
              </a>
              <Link
                href={`/${locale}/docs/quickstart`}
                className="rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
              >
                {h.ctaSecondary}
              </Link>
            </div>
            {/* 예시 공개 패키지 — 고객사가 아님. 미러/서빙할 수 있는 공개 패키지 예시로 정직하게 표기. */}
            <div className="mt-9">
              <div className="text-2xs font-semibold text-ink-3">
                {h.examplesLabel}
              </div>
              <div className="mt-3 flex flex-wrap gap-2">
                {h.examples.map((pkg) => (
                  <span
                    key={pkg}
                    className="rounded-md border border-line bg-surface px-2.5 py-1 font-mono text-xs text-ink-2"
                  >
                    {pkg}
                  </span>
                ))}
              </div>
            </div>
          </div>

          {/* 예시용 터미널 목업 — 실제 swift 명령. 조작된 지표(패키지 수·시간)는 넣지 않는다. */}
          <div className="overflow-hidden rounded-lg border border-line bg-surface shadow-sm">
            <div className="flex items-center gap-2 border-b border-line px-4 py-3">
              <span
                aria-hidden="true"
                className="h-2.5 w-2.5 rounded-full bg-line-strong"
              />
              <span
                aria-hidden="true"
                className="h-2.5 w-2.5 rounded-full bg-line-strong"
              />
              <span
                aria-hidden="true"
                className="h-2.5 w-2.5 rounded-full bg-line-strong"
              />
              <span className="ml-2 font-mono text-2xs text-ink-3">
                {h.terminalLabel}
              </span>
            </div>
            <div className="overflow-x-auto px-4 py-4 font-mono text-xs leading-relaxed">
              <div className="whitespace-nowrap text-ink-2">
                <span className="text-accent-ink">$</span> swift
                package-registry set \
              </div>
              <div className="whitespace-nowrap pl-4 text-ink-2">
                https://registry.swiftregistry.io
              </div>
              <div className="mt-2 whitespace-nowrap text-ink-3">
                // Package.swift
              </div>
              <div className="whitespace-nowrap text-ink-2">
                .package(id: &quot;mycompany.design-system&quot;, from:
                &quot;1.2.0&quot;)
              </div>
              <div className="mt-2 whitespace-nowrap text-ink-2">
                <span className="text-accent-ink">$</span> swift package resolve
              </div>
              <div className="mt-1 flex items-center gap-2 whitespace-nowrap text-success">
                <span>
                  <span aria-hidden="true">✓</span> {h.terminalDone}
                </span>
                <span
                  aria-hidden="true"
                  className="inline-block h-3.5 w-2 bg-accent motion-safe:animate-pulse"
                />
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* ---------- PROBLEM ---------- */}
      <section className="mx-auto max-w-6xl px-6 py-20">
        <Eyebrow>{h.problemEy}</Eyebrow>
        <h2 className="mt-3 max-w-3xl text-2xl font-extrabold leading-tight tracking-tight text-ink sm:text-3xl">
          {h.problemTitle}
        </h2>
        <div className="mt-9 grid gap-4 sm:grid-cols-3">
          {problems.map((p) => (
            <Card key={p.t}>
              <h3 className="text-base font-bold text-ink">{p.t}</h3>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">{p.d}</p>
            </Card>
          ))}
        </div>
      </section>

      {/* ---------- SOLUTION ---------- */}
      <section className="border-y border-line bg-surface">
        <div className="mx-auto max-w-6xl px-6 py-20">
          <Eyebrow>{h.solEy}</Eyebrow>
          <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink sm:text-3xl">
            {h.solTitle}
          </h2>
          <p className="mt-3 max-w-2xl text-base leading-relaxed text-ink-2">
            {h.solSub}
          </p>
          <div className="mt-9 grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {solutions.map((s) => (
              <div
                key={s.n}
                className="rounded-lg border border-line bg-canvas p-5"
              >
                <div className="font-mono text-xl font-extrabold text-accent-ink">
                  {s.n}
                </div>
                <h3 className="mt-3 text-sm font-bold text-ink">{s.t}</h3>
                <p className="mt-2 text-xs leading-relaxed text-ink-2">{s.d}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* ---------- HOW IT WORKS ---------- */}
      <section className="mx-auto max-w-6xl px-6 py-20">
        <Eyebrow>{h.howEy}</Eyebrow>
        <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink sm:text-3xl">
          {h.howTitle}
        </h2>
        <div className="mt-9 grid items-center gap-10 lg:grid-cols-2">
          <ol className="flex flex-col gap-2">
            {steps.map((s, i) => (
              <li key={s.t} className="flex gap-4 rounded-lg p-4">
                <span
                  aria-hidden="true"
                  className="flex h-8 w-8 flex-shrink-0 items-center justify-center rounded-md bg-[rgba(240,81,56,0.10)] font-mono text-sm font-extrabold text-accent-ink"
                >
                  {i + 1}
                </span>
                <div>
                  <h3 className="text-base font-bold text-ink">{s.t}</h3>
                  <p className="mt-1 text-sm leading-relaxed text-ink-2">
                    {s.d}
                  </p>
                </div>
              </li>
            ))}
          </ol>
          {/* Package.swift 목업 — url→id 전환 예시. */}
          <div className="overflow-hidden rounded-lg border border-line bg-surface">
            <div className="border-b border-line px-4 py-2 font-mono text-2xs text-ink-3">
              Package.swift
            </div>
            <div className="overflow-x-auto px-4 py-4 font-mono text-xs leading-loose">
              <div
                aria-hidden="true"
                className="whitespace-nowrap text-ink-3 line-through"
              >
                .package(url: &quot;https://github.com/mycompany/design-system.git&quot;,
                from: &quot;1.2.0&quot;)
              </div>
              <div
                aria-hidden="true"
                className="mt-1 whitespace-nowrap text-ink-2"
              >
                .package(id: &quot;mycompany.design-system&quot;, from:
                &quot;1.2.0&quot;)
              </div>
              <div className="mt-4 inline-flex items-center gap-2 rounded-md border border-line px-2.5 py-1 text-2xs font-semibold text-success">
                <span aria-hidden="true">✓</span> {h.howDone}
              </div>
            </div>
          </div>
        </div>
      </section>

      {/* ---------- SUPPLY-CHAIN SECURITY ---------- */}
      <section className="border-t border-line bg-surface">
        <div className="mx-auto max-w-6xl px-6 py-20">
          <Eyebrow>{h.secEy}</Eyebrow>
          <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink sm:text-3xl">
            {h.secTitle}
          </h2>
          <div className="mt-9 grid gap-4 sm:grid-cols-2">
            {secItems.map((s) => (
              <div
                key={s.t}
                className="rounded-lg border border-line bg-canvas p-5"
              >
                <h3 className="text-sm font-bold text-ink">{s.t}</h3>
                <p className="mt-2 text-sm leading-relaxed text-ink-2">{s.d}</p>
              </div>
            ))}
          </div>
        </div>
      </section>

      {/* ---------- FINAL CTA ---------- */}
      <section className="border-t border-line">
        <div className="mx-auto max-w-6xl px-6 py-24 text-center">
          <h2 className="text-3xl font-extrabold tracking-tight text-ink sm:text-4xl">
            {h.ctaTitle}
          </h2>
          <p className="mt-4 text-md text-ink-2">{h.ctaSub}</p>
          <div className="mt-8 flex flex-wrap justify-center gap-3">
            <a
              href={appHref(`/${locale}/signup`)}
              className="rounded-lg bg-accent px-6 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
            >
              {h.ctaPrimary}
            </a>
            <Link
              href={`/${locale}/docs/quickstart`}
              className="rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
            >
              {h.ctaSecondary}
            </Link>
          </div>
        </div>
      </section>
    </main>
  );
}
