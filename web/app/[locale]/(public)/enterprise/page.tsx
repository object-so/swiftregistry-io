import { publicMetadata } from "@/lib/seo";
import { Fragment } from "react";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";
import { CodeBlock } from "@/components/CodeBlock";

// 영업 문의(ctaSales)는 전용 /contact-sales 라우트로 보낸다(#231). 보안 패키지 요청(ctaSecurity)은
// 영업이 아닌 보안 채널이고 github.com이 차단될 수 있는 네트워크를 겨냥하므로 메일(org 정본 연락처)로 유지한다.
const SALES_MAILTO = "mailto:root@object.so?subject=Swift%20Registry%20Enterprise";
const MODELS_ID = "deployment-models";

// 터미널 출력은 기술 텍스트라 로케일 무관 — 디자인 원문 그대로 컴포넌트에 고정한다.
const BEFORE_LINES: { text: string; tone?: "error" | "success" }[] = [
  { text: "$ xcodebuild -resolvePackageDependencies" },
  { text: "error: failed to clone https://github.com/...", tone: "error" },
  { text: "fatal: unable to access github.com:", tone: "error" },
  { text: "Could not resolve host (blocked by policy)", tone: "error" },
];
const AFTER_LINES: { text: string; tone?: "error" | "success" }[] = [
  { text: "$ xcodebuild -resolvePackageDependencies" },
  { text: "Resolving via registry.company.internal", tone: "success" },
  { text: "Fetched apple.swift-log 1.5.0 (registry)", tone: "success" },
  { text: "Build complete · 0 GitHub requests", tone: "success" },
];
// 실제 CLI: `swiftregistry mirror check`(#75/#76). `--deny-public-host`는 boolean 플래그로
// 공개 호스트(github.com 등) 의존을 전부 위반으로 본다(MirrorCommands.swift MirrorCheck).
// 복사 버튼이 code를 verbatim 복사하므로 프롬프트($)를 넣지 않는다 — 붙여넣어 바로 실행 가능하게.
// 미러 기반 설정 검증이므로 mirror-aware 플래그(--fail-on-registry-miss + --mirror-map)를 쓴다.
// --deny-public-host는 미러로 해소돼도 공개 호스트 의존을 전부 위반으로 봐(exit 1) "미러 구성 PASS" 서사와 모순.
const MIRROR_CHECK_CMD = `swiftregistry mirror check \\
    --path MyApp.xcworkspace \\
    --mirror-map mirrors.json \\
    --fail-on-registry-miss`;

// 배포 모델 아이콘 — 장식용(aria-hidden), 번역 대상이 아니므로 위치 인덱스로 매핑한다.
const MODEL_ICONS = [
  // grid
  <>
    <rect x="3" y="3" width="7" height="7" rx="1.5" />
    <rect x="14" y="3" width="7" height="7" rx="1.5" />
    <rect x="3" y="14" width="7" height="7" rx="1.5" />
    <rect x="14" y="14" width="7" height="7" rx="1.5" />
  </>,
  // shield
  <path key="s" d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />,
  // box
  <>
    <path d="M21 8l-9-5-9 5v8l9 5 9-5z" />
    <path d="M3 8l9 5 9-5" />
    <path d="M12 21v-8" />
  </>,
  // plug
  <>
    <path d="M9 2v6M15 2v6" />
    <path d="M6 8h12v3a6 6 0 0 1-12 0z" />
    <path d="M12 17v5" />
  </>,
];

function Terminal({
  lines,
  label,
}: {
  lines: { text: string; tone?: "error" | "success" }[];
  label: string;
}) {
  return (
    <pre
      aria-label={label}
      className="mt-3 overflow-x-auto whitespace-pre-wrap break-all rounded-lg border border-line bg-canvas p-4 font-mono text-xs leading-relaxed text-ink-2"
    >
      {lines.map((l, i) => (
        <div
          key={i}
          className={
            l.tone === "error"
              ? "text-error"
              : l.tone === "success"
                ? "text-success"
                : undefined
          }
        >
          {l.text}
        </div>
      ))}
    </pre>
  );
}

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/enterprise", {
    title: `${t.enterprise.heroTitle} — Swift Registry`,
    description: t.enterprise.heroSub,
  });
}

const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";
const CTA_SECONDARY =
  "inline-flex items-center justify-center rounded-lg border border-line px-5 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink";

export default async function EnterprisePage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const e = t.enterprise;
  const cb = t.codeBlock;

  return (
    <main>
      {/* Hero band */}
      <section className="border-b border-line bg-surface">
        <div className="mx-auto max-w-5xl px-6 py-16 sm:py-20">
          <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
            {e.eyebrow}
          </p>
          <h1 className="mt-3 max-w-3xl text-4xl font-extrabold leading-tight tracking-tighter text-ink">
            {e.heroTitle}
          </h1>
          <p className="mt-4 max-w-2xl text-md leading-relaxed text-ink-2">
            {e.heroSub}
          </p>
          <div className="mt-5 inline-flex items-center gap-2.5 rounded-lg border border-accent/30 bg-accent/10 px-4 py-2">
            <svg
              width="17"
              height="17"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              aria-hidden="true"
              className="text-accent"
            >
              <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
            </svg>
            <span className="font-mono text-sm font-bold text-accent-ink">
              {e.keyMsg}
            </span>
          </div>
          <div className="mt-7 flex flex-wrap gap-3">
            <Link href={`/${locale}/contact-sales`} className={CTA_PRIMARY}>
              {e.ctaSales}
            </Link>
            <Link href={`/${locale}/deployment`} className={CTA_SECONDARY}>
              {e.ctaCompare}
            </Link>
          </div>
        </div>
      </section>

      <div className="mx-auto max-w-5xl px-6 py-14 sm:py-20">
        {/* Before / after — no GitHub during build */}
        <div className="grid gap-4 sm:grid-cols-2">
          <Card>
            <div className="text-2xs font-bold uppercase tracking-wide text-error">
              {e.beforeLabel}
            </div>
            <Terminal lines={BEFORE_LINES} label={e.beforeLabel} />
          </Card>
          <Card>
            <div className="text-2xs font-bold uppercase tracking-wide text-success">
              {e.afterLabel}
            </div>
            <Terminal lines={AFTER_LINES} label={e.afterLabel} />
          </Card>
        </div>

        {/* Deployment models */}
        <h2
          id={MODELS_ID}
          className="mt-16 scroll-mt-20 text-xl font-extrabold tracking-tight text-ink"
        >
          {e.modelsTitle}
        </h2>
        <div className="mt-5 grid gap-4 sm:grid-cols-2">
          {e.models.map((m, i) => {
            // 아이콘은 위치 인덱스 매핑 — 번역만으로 모델이 추가돼도 빈 아이콘 상자를 그리지 않도록 가드.
            const icon = MODEL_ICONS[i];
            return (
              <Card key={m.t}>
                <div className="flex items-center gap-3">
                  {icon ? (
                    <span
                      aria-hidden="true"
                      className="grid size-10 shrink-0 place-items-center rounded-lg bg-accent/10 text-accent"
                    >
                      <svg
                        width="18"
                        height="18"
                        viewBox="0 0 24 24"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth="2"
                      >
                        {icon}
                      </svg>
                    </span>
                  ) : null}
                  <h3 className="text-md font-extrabold tracking-snug text-ink">
                    {m.t}
                  </h3>
                </div>
                <p className="mt-3 text-sm leading-relaxed text-ink-2">{m.d}</p>
              </Card>
            );
          })}
        </div>

        {/* Network topology */}
        <h2 className="mt-16 text-xl font-extrabold tracking-tight text-ink">
          {e.netTitle}
        </h2>
        <div className="mt-5 rounded-lg border border-line bg-surface p-6 sm:p-8">
          {e.diagrams.map((d, di) => (
            <div
              key={di}
              className={`flex flex-wrap items-center justify-center gap-y-2 ${
                di > 0 ? "mt-5" : ""
              }`}
            >
              {d.nodes.map((n, ni) => (
                <Fragment key={ni}>
                  <span
                    className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-md border px-3 py-2 font-mono text-xs font-semibold ${
                      n.int
                        ? "border-accent/40 bg-accent/10 text-accent-ink"
                        : "border-line bg-canvas text-ink-2"
                    }`}
                  >
                    {/* 내부 노드는 색 외에 잠금 아이콘(가시)+sr-only 텍스트로 신뢰 경계를 표시 — WCAG 1.4.1 */}
                    {n.int ? (
                      <svg
                        width="12"
                        height="12"
                        viewBox="0 0 24 24"
                        fill="none"
                        stroke="currentColor"
                        strokeWidth="2.2"
                        aria-hidden="true"
                        className="shrink-0"
                      >
                        <rect x="5" y="11" width="14" height="10" rx="2" />
                        <path d="M8 11V7a4 4 0 0 1 8 0v4" />
                      </svg>
                    ) : null}
                    {n.label}
                    {n.int ? (
                      <span className="sr-only"> ({e.netInternalLabel})</span>
                    ) : null}
                  </span>
                  {ni < d.nodes.length - 1 ? (
                    <span
                      aria-hidden="true"
                      className="px-2 font-mono text-accent"
                    >
                      →
                    </span>
                  ) : null}
                </Fragment>
              ))}
            </div>
          ))}
          <p className="mt-4 flex items-center justify-center gap-1.5 text-2xs text-ink-3">
            <svg
              width="12"
              height="12"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.2"
              aria-hidden="true"
              className="shrink-0"
            >
              <rect x="5" y="11" width="14" height="10" rx="2" />
              <path d="M8 11V7a4 4 0 0 1 8 0v4" />
            </svg>
            {e.netLegend}
          </p>
        </div>

        {/* Enterprise features */}
        <h2 className="mt-16 text-xl font-extrabold tracking-tight text-ink">
          {e.featTitle}
        </h2>
        <div className="mt-5 grid gap-2.5 sm:grid-cols-2 md:grid-cols-3">
          {e.features.map((f) => (
            <div
              key={f}
              className="flex items-center gap-2 rounded-lg border border-line bg-surface px-4 py-3"
            >
              <svg
                width="15"
                height="15"
                viewBox="0 0 24 24"
                fill="none"
                stroke="currentColor"
                strokeWidth="2.4"
                aria-hidden="true"
                className="shrink-0 text-success"
              >
                <path d="M20 6 9 17l-5-5" />
              </svg>
              <span className="text-xs text-ink-2">{f}</span>
            </div>
          ))}
        </div>

        {/* Bottom CTAs */}
        <div className="mt-12 flex flex-wrap justify-center gap-3">
          <Link href={`/${locale}/contact-sales`} className={CTA_PRIMARY}>
            {e.ctaSales}
          </Link>
          <a href={SALES_MAILTO} className={CTA_SECONDARY}>
            {e.ctaSecurity}
          </a>
        </div>
      </div>

      {/* No GitHub required — network validation */}
      <section className="border-t border-line bg-surface">
        <div className="mx-auto max-w-4xl px-6 py-16 sm:py-20">
          <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
            {e.ng.eyebrow}
          </p>
          <h2 className="mt-3 max-w-2xl text-3xl font-extrabold leading-tight tracking-tighter text-ink">
            {e.ng.title}
          </h2>
          <p className="mt-4 max-w-2xl text-md leading-relaxed text-ink-2">
            {e.ng.sub}
          </p>

          <h3 className="mt-10 text-md font-extrabold text-ink">
            {e.ng.detectTitle}
          </h3>
          <div className="mt-3 flex flex-wrap gap-2">
            {e.ng.hosts.map((h) => (
              <span
                key={h}
                className="rounded-md border border-error/30 bg-error/10 px-3 py-1.5 font-mono text-xs text-error"
              >
                {h}
              </span>
            ))}
          </div>

          <h3 className="mt-9 text-md font-extrabold text-ink">
            {e.ng.validateTitle}
          </h3>
          <CodeBlock
            className="mt-3"
            code={MIRROR_CHECK_CMD}
            language="terminal"
            copyLabel={cb.copy}
            copiedLabel={cb.copied}
            failedLabel={cb.failed}
            regionLabel={cb.region}
          />

          <h3 className="mt-9 text-md font-extrabold text-ink">
            {e.ng.resultTitle}
          </h3>
          <ul className="mt-3 divide-y divide-line overflow-hidden rounded-lg border border-line bg-canvas">
            {e.ng.results.map((r) => (
              <li key={r} className="flex items-center gap-3 px-4 py-3">
                <span className="shrink-0 rounded bg-success/10 px-2 py-0.5 font-mono text-2xs font-extrabold text-success">
                  PASS
                </span>
                <span className="text-sm text-ink-2">{r}</span>
              </li>
            ))}
          </ul>
        </div>
      </section>
    </main>
  );
}
