import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 상수(enterprise/contact-sales 관례).
const EYEBROW = "DEPLOYMENT";

// 배포 등급 5개는 여기(/deployment)에서 비교한다. Header nav는 건드리지 않고 enterprise의
// "compare" CTA(현재 #deployment-models 앵커) 및 교차링크로 도달한다 — 스코프 크립 방지.
const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/deployment", {
    title: `${t.deployment.depTitle} — Swift Registry`,
    description: t.deployment.depSub,
  });
}

export default async function DeploymentPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const d = getDictionary(locale).deployment;

  return (
    <main className="mx-auto max-w-6xl px-6 py-14 sm:py-20">
      {/* Header */}
      <div className="mx-auto max-w-2xl text-center">
        <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
          {EYEBROW}
        </p>
        <h1 className="mt-3 text-4xl font-extrabold leading-tight tracking-tighter text-ink">
          {d.depTitle}
        </h1>
        <p className="mt-4 text-md leading-relaxed text-ink-2">{d.depSub}</p>
      </div>

      {/* ROADMAP disclaimer — 정직 프레이밍. 오늘은 관리형 Cloud만 제공, 아래 매트릭스는 로드맵/개발 중.
          색이 유일 신호가 되지 않도록 아이콘+본문 텍스트로 의미를 전달(WCAG 1.4.1). */}
      <div className="mx-auto mt-6 flex max-w-2xl items-start gap-2.5 rounded-lg border border-warning/40 bg-warning/10 px-4 py-3">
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
        <p className="text-sm leading-relaxed text-ink">{d.depRoadmapNote}</p>
      </div>

      {/* Comparison matrix — 시맨틱 <table>. 좁은 화면에서 가로 스크롤(overflow-x-auto). */}
      <div className="mt-9 overflow-x-auto rounded-lg border border-line">
        <table className="w-full min-w-[880px] border-collapse text-left">
          <thead>
            <tr className="bg-surface">
              <th
                scope="col"
                className="sticky left-0 z-10 border-b border-line bg-surface px-4 py-4 text-2xs font-bold text-ink-3"
              >
                {d.depRowLabel}
              </th>
              {d.cols.map((c, i) => (
                // ponytail: accent 컬러는 마지막 2개 등급(Enterprise Server/Air-gapped, 자체 호스팅)에만 —
                // 디자인상 위치 고정 5열이라 인덱스 매핑. 헤더 강조 전용이며 본문 셀 색과 무관.
                <th
                  key={c.label}
                  scope="col"
                  className={`whitespace-nowrap border-b border-line px-4 py-4 text-xs font-extrabold ${
                    i >= 3 ? "text-accent-ink" : "text-ink"
                  }`}
                >
                  {c.label}
                </th>
              ))}
            </tr>
          </thead>
          <tbody className="divide-y divide-line">
            {d.rows.map((r) => (
              <tr key={r.label}>
                <th
                  scope="row"
                  className="sticky left-0 z-10 bg-canvas px-4 py-3 text-left text-xs font-semibold text-ink-2"
                >
                  {r.label}
                </th>
                {r.cells.map((v, ci) => {
                  // 불리언 셀은 "yes"/"no" 마커 → ✓/— 텍스트. 색은 강조일 뿐 유일 신호가 아니며(✓/—는
                  // 텍스트), 스크린리더 문맥은 aria-label(포함/미포함)로 보강 — WCAG 1.4.1.
                  const yes = v === "yes";
                  const no = v === "no";
                  if (yes || no) {
                    return (
                      <td key={ci} className="px-4 py-3 text-sm">
                        <span
                          role="img"
                          aria-label={yes ? d.depYes : d.depNo}
                          className={yes ? "text-success" : "text-ink-3"}
                        >
                          {yes ? "✓" : "—"}
                        </span>
                      </td>
                    );
                  }
                  // ponytail: 디자인의 mono() 가격 셀 폰트는 장식이라 생략 — 값은 텍스트 그대로 렌더.
                  return (
                    <td key={ci} className="px-4 py-3 text-xs text-ink-2">
                      {v}
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      {/* Contact CTA — 라우트 존재(/contact-sales). */}
      <div className="mt-8 text-center">
        <Link href={`/${locale}/contact-sales`} className={CTA_PRIMARY}>
          {d.depCta}
        </Link>
      </div>
    </main>
  );
}
