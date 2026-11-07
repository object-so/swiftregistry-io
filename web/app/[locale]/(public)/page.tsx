import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { appHref } from "@/lib/urls";
import { Card } from "@/components/Card";
import { CodeBlock } from "@/components/CodeBlock";

const PILLAR_PATHS: Record<string, string> = {
  box: "M12 2 3 7v10l9 5 9-5V7l-9-5ZM3 7l9 5 9-5M12 12v10",
  layers: "m12 3 10 5-10 5L2 8l10-5ZM2 12l10 5 10-5M2 16l10 5 10-5",
  chart: "M3 3v18h18M7 16v-5M12 16V7M17 16v-9",
  shield: "M12 3 3 7v5c0 5 9 9 9 9s9-4 9-9V7l-9-4Zm-5 9 3 3 7-7",
  plug: "M8 3v5m8-5v5M5 8h14v3a7 7 0 0 1-14 0V8Zm7 10v4",
};

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "", { title: t.wordmark, description: t.tagline });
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
    <main className="sr-public-home">
      {/* ---------- HERO ---------- */}
      <section className="relative overflow-hidden border-b border-line">
        {/* 우상단 오렌지 라디얼 글로우 — 장식이므로 aria-hidden. */}
        <div
          aria-hidden="true"
          className="pointer-events-none absolute inset-0 bg-[radial-gradient(ellipse_60%_50%_at_78%_0%,rgba(240,81,56,0.14),transparent_65%)]"
        />
        <div className="relative mx-auto grid max-w-6xl items-center gap-14 px-6 pb-20 pt-[84px] lg:grid-cols-[minmax(0,1.05fr)_minmax(0,.95fr)]">
          <div>
            <span className="inline-flex items-center rounded-full border border-line bg-[rgba(240,81,56,0.10)] px-3 py-1 font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
              {h.eyebrow}
            </span>
            <h1 className="mt-5 max-w-xl text-[clamp(32px,4.6vw,52px)] font-extrabold leading-[1.12] tracking-[-0.04em] text-ink [text-wrap:balance]">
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
                className="sr-control rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
              >
                {h.ctaPrimary}
              </a>
              <Link
                href={`/${locale}/docs/quickstart`}
                className="sr-control rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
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

          <div className="min-w-0" data-testid="hero-terminal">
            <div className="overflow-hidden rounded-[14px] border border-[#2C3442] bg-[#0D1117] text-[#C8CFDB] shadow-[0_0_0_1px_rgba(240,81,56,.18),0_12px_44px_rgba(240,81,56,.12)]">
              <div className="flex items-center gap-2 border-b border-[#2C3442] bg-white/[.02] px-3.5 py-3">
                <span aria-hidden="true" className="size-[11px] shrink-0 rounded-full bg-[#FF5F57]" />
                <span aria-hidden="true" className="size-[11px] shrink-0 rounded-full bg-[#FEBC2E]" />
                <span aria-hidden="true" className="size-[11px] shrink-0 rounded-full bg-[#28C840]" />
                <span className="ml-2 min-w-0 flex-1 truncate font-mono text-xs text-[#A4ADBC]">{h.terminalLabel}</span>
                <span className="shrink-0 rounded-full border border-[#2C3442] px-2 py-0.5 text-[11px] font-semibold text-[#A4ADBC]">{h.terminalExample}</span>
              </div>
              <div tabIndex={0} role="region" aria-label={`${t.codeBlock.region} (${h.terminalLabel})`} className="overflow-x-auto px-[18px] py-5 font-mono text-[13.5px] leading-[2]">
                <code className="block">
                  <span className="block whitespace-nowrap"><span className="text-[#5A93E8]">$</span>{" swift package-registry set "}{"\\"}</span>{"\n"}
                  <span className="block whitespace-pre text-[#7ED4A6]">{"  https://registry.swiftregistry.io"}</span>{"\n"}
                  <span className="my-1.5 block whitespace-nowrap text-[#A4ADBC]">{"// Package.swift"}</span>{"\n"}
                  <span className="block whitespace-nowrap"><span className="text-[#E879A6]">.package</span>(<span className="text-[#E8B04B]">id</span>: <span className="text-[#7ED4A6]">{`"mycompany.design-system"`}</span>, <span className="text-[#E8B04B]">from</span>: <span className="text-[#7ED4A6]">{`"1.2.0"`}</span>)</span>{"\n"}
                  <span className="mt-2.5 block whitespace-nowrap"><span className="text-[#5A93E8]">$</span>{" swift package resolve"}</span>{"\n"}
                  <span className="flex w-max items-center gap-2.5 whitespace-nowrap"><span className="text-[#A4ADBC]">… {h.terminalDone}</span><span className="rounded-full border border-dashed border-[#2C3442] px-2 font-sans text-[11px] font-semibold leading-5 text-[#A4ADBC]">{h.terminalOutput}</span></span>
                  <span aria-hidden="true" className="block h-[18px]"><span className="inline-block h-[15px] w-2 bg-accent sr-terminal-cursor" /></span>
                </code>
              </div>
            </div>
            <CodeBlock compact code="swift package-registry set https://registry.swiftregistry.io" copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} className="mt-3" />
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
            <Card key={p.t} className="rounded-[14px]">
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
                className="rounded-[14px] border border-line bg-canvas p-6"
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

      <section className="border-t border-line bg-surface">
        <div className="mx-auto max-w-6xl px-6 py-20">
          <Eyebrow>{h.pillarsEy}</Eyebrow>
          <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink [text-wrap:balance] sm:text-[34px]">{h.pillarsTitle}</h2>
          <div className="mt-9 grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {h.pillars.map(p => <Card key={p.t} className="rounded-[14px]">
              <span aria-hidden="true" className="grid size-10 place-items-center rounded-[11px] bg-accent-soft text-accent-ink">
                <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinejoin="round"><path d={PILLAR_PATHS[p.ic]} /></svg>
              </span>
              <h3 className="mt-4 text-base font-bold text-ink">{p.t}</h3>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">{p.d}</p>
            </Card>)}
          </div>
        </div>
      </section>

      <section className="mx-auto max-w-6xl px-6 py-20">
        <Eyebrow>{h.benchEy}</Eyebrow>
        <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink [text-wrap:balance] sm:text-[34px]">{h.benchTitle}</h2>
        <p className="mt-2.5 text-sm leading-relaxed text-ink-2">{h.benchSub}</p>
        <div className="mt-8 grid gap-4 md:grid-cols-2">
          {h.measureSteps.map(step => <Card key={step.t} className="min-w-0 rounded-[14px]">
            <h3 className="text-[15px] font-bold text-ink">{step.t}</h3>
            <p className="mb-3 mt-3 text-sm leading-relaxed text-ink-2">{step.d}</p>
            <CodeBlock code={step.code} copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} regionLabel={t.codeBlock.region} />
          </Card>)}
        </div>
      </section>

      {/* ---------- SUPPLY-CHAIN SECURITY ---------- */}
      <section className="border-t border-line bg-surface">
        <div className="mx-auto grid max-w-6xl gap-12 px-6 py-20 lg:grid-cols-[minmax(0,.8fr)_minmax(0,1.2fr)]">
          <div>
          <Eyebrow>{h.secEy}</Eyebrow>
          <h2 className="mt-3 text-2xl font-extrabold tracking-tight text-ink sm:text-3xl">
            {h.secTitle}
          </h2>
          <p className="mt-4 text-[15px] leading-relaxed text-ink-2">{h.securityWhy}</p>
          <p className="mt-4 text-sm leading-relaxed text-ink-2">{h.securityLimit}</p>
          <div className="mt-6 flex flex-wrap gap-3">
            <Link href={`/${locale}/docs/quickstart`} className="rounded-[10px] bg-accent px-4 py-3 text-sm font-semibold text-on-accent hover:bg-accent-hover">{h.ctaSecondary}</Link>
            <Link href={`/${locale}/trust`} className="rounded-[10px] border border-line px-4 py-3 text-sm font-semibold text-ink hover:border-line-strong">{h.secEy}</Link>
          </div>
          </div>
          <div className="grid gap-3.5 sm:grid-cols-2">
            {secItems.map((s) => (
              <div
                key={s.t}
                className="rounded-[14px] border border-line bg-canvas p-6"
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
              className="sr-control rounded-lg bg-accent px-6 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
            >
              {h.ctaPrimary}
            </a>
            <Link
              href={`/${locale}/docs/quickstart`}
              className="sr-control rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
            >
              {h.ctaSecondary}
            </Link>
          </div>
        </div>
      </section>
    </main>
  );
}
