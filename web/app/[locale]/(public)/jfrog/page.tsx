import { publicMetadata } from "@/lib/seo";
import { Fragment } from "react";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 상수(enterprise/deployment 관례).
const EYEBROW = "ENTERPRISE · JFROG";

// enterprise 페이지와 동일한 primary CTA 스타일. jfrog는 Header nav에 없고 enterprise/deployment
// 교차링크로 도달한다(스코프 크립 방지) — 현재는 orphan 라우트.
const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";

// 예시(illustrative) 설정 명령 — JFrog 백엔드 플로우는 로드맵 기능이라 오늘 동작하지 않는다.
// 복사 버튼 없는 비복사 <pre>로 렌더하고(붙여넣어 실행 가능한 것처럼 보이지 않게), 프롬프트($)도 넣지 않는다.
// --backend jfrog / --registry 는 아직 존재하지 않는 계획 플래그다(정직 프레이밍).
const JF_CMD_ILLUSTRATIVE = `swiftregistry setup xcode \\
    --path MyApp.xcworkspace \\
    --registry https://artifactory.company.internal/artifactory/api/swift/swift-virtual \\
    --backend jfrog`;

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/jfrog", {
    title: `${t.jfrog.jfTitle} — Swift Registry`,
    description: `${t.jfrog.jfRoadmapNote} ${t.jfrog.jfSub}`,
  });
}

export default async function JfrogPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const j = getDictionary(locale).jfrog;

  return (
    <main className="mx-auto max-w-4xl px-6 py-14 sm:py-20">
      {/* Header */}
      <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
        {EYEBROW}
      </p>
      <h1 className="mt-3 max-w-2xl text-4xl font-extrabold leading-tight tracking-tighter text-ink">
        {j.jfTitle}
      </h1>
      <p className="mt-4 max-w-2xl text-md leading-relaxed text-ink-2">
        {j.jfSub}
      </p>

      {/* ROADMAP disclaimer — 정직 프레이밍. JFrog 연동은 Enterprise Server 로드맵 기능(미출시).
          색이 유일 신호가 되지 않도록 아이콘+본문 텍스트로 의미를 전달(WCAG 1.4.1). */}
      <div className="mt-6 flex max-w-2xl items-start gap-2.5 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3">
        <svg
          width="18"
          height="18"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="2"
          aria-hidden="true"
          className="mt-0.5 shrink-0 text-warning"
        >
          <circle cx="12" cy="12" r="9" />
          <path d="M12 11v5" />
          <path d="M12 8h.01" />
        </svg>
        <p className="text-sm leading-relaxed text-ink">{j.jfRoadmapNote}</p>
      </div>

      {/* Network topology — 내부 노드는 색 외에 잠금 아이콘(가시)+sr-only 텍스트로 신뢰 경계를 표시(WCAG 1.4.1).
          enterprise 페이지 다이어그램과 동일 패턴. 좁은 화면에서 flex-wrap. */}
      <div className="mt-8 rounded-lg border border-line bg-surface p-6 sm:p-8">
        <div className="flex flex-wrap items-center justify-center gap-y-2">
          {j.jfDiagram.map((n, ni) => (
            <Fragment key={ni}>
              <span
                className={`inline-flex items-center gap-1.5 whitespace-nowrap rounded-md border px-3 py-2 font-mono text-xs font-semibold ${
                  n.int
                    ? "border-accent/40 bg-accent/10 text-accent-ink"
                    : "border-line bg-canvas text-ink-2"
                }`}
              >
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
                  <span className="sr-only"> ({j.jfInternalLabel})</span>
                ) : null}
              </span>
              {ni < j.jfDiagram.length - 1 ? (
                <span aria-hidden="true" className="px-2 font-mono text-accent">
                  →
                </span>
              ) : null}
            </Fragment>
          ))}
        </div>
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
          {j.jfLegend}
        </p>
      </div>

      {/* Feature list — 체크마크 항목 */}
      <div className="mt-6 grid gap-2.5 sm:grid-cols-2">
        {j.jfFeatures.map((f) => (
          <div
            key={f}
            className="flex items-start gap-2 rounded-lg border border-line bg-surface px-4 py-3"
          >
            <svg
              width="15"
              height="15"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2.4"
              aria-hidden="true"
              className="mt-0.5 shrink-0 text-success"
            >
              <path d="M20 6 9 17l-5-5" />
            </svg>
            <span className="text-sm text-ink-2">{f}</span>
          </div>
        ))}
      </div>

      {/* Setup command — 예시/계획 config. 동작하는 명령이 아니므로 복사 버튼 없는 비복사 <pre>로
          렌더하고, jfCmdNote로 "예시/미출시"임을 명시한다(정직 프레이밍). */}
      <h2 className="mt-14 text-xl font-extrabold tracking-tight text-ink">
        {j.jfCmdTitle}
      </h2>
      <p className="mt-2 flex items-start gap-1.5 text-xs leading-relaxed text-warning">
        <svg
          width="14"
          height="14"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="2"
          aria-hidden="true"
          className="mt-0.5 shrink-0"
        >
          <circle cx="12" cy="12" r="9" />
          <path d="M12 11v5" />
          <path d="M12 8h.01" />
        </svg>
        {j.jfCmdNote}
      </p>
      <pre
        aria-label={j.jfCmdTitle}
        className="mt-3 overflow-x-auto whitespace-pre-wrap break-all rounded-lg border border-line bg-canvas p-4 font-mono text-xs leading-relaxed text-ink-2"
      >
        {JF_CMD_ILLUSTRATIVE}
      </pre>

      {/* Contact CTA — 존재하는 /contact-sales 라우트로 링크 */}
      <div className="mt-12 flex justify-center">
        <Link href={`/${locale}/contact-sales`} className={CTA_PRIMARY}>
          {j.jfCta}
        </Link>
      </div>
    </main>
  );
}
