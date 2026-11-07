import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";
import { Badge } from "@/components/Badge";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 i18n에 넣지 않고 상수로 둔다.
const EYEBROW = "USE CASES";

// ponytail: 이 라우트는 아직 Header 상단 내비에 연결하지 않는다(디자인상 use-cases는 top-nav 항목이
// 아니며, 교차 링크는 이후 슬라이스에서 추가). 의도된 미연결이지 버그가 아니다.

// 케이스 아이콘 — 장식용(aria-hidden), 번역 대상이 아니므로 위치 인덱스로 매핑한다(디자인 ic() 원본 path).
// 번역만으로 케이스가 추가돼도 빈 아이콘 상자를 그리지 않도록 렌더 시 가드한다.
const CASE_ICONS = [
  // box
  <>
    <path d="M21 8l-9-5-9 5v8l9 5 9-5z" />
    <path d="M3 8l9 5 9-5M12 13v8" />
  </>,
  // layers
  <>
    <path d="M12 3l9 5-9 5-9-5 9-5z" />
    <path d="M3 13l9 5 9-5" />
  </>,
  // shield
  <>
    <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
    <path d="M9 12l2 2 4-4" />
  </>,
  // list
  <path key="list" d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01" />,
  // chart
  <>
    <path d="M3 3v18h18" />
    <path d="M7 14l4-4 3 3 5-6" />
  </>,
];

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/use-cases", {
    title: `${t.useCases.ucTitle} — Swift Registry`,
    description: t.useCases.ucSub,
  });
}

export default async function UseCasesPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const u = getDictionary(locale).useCases;

  return (
    <main className="mx-auto max-w-5xl px-6 py-14 sm:py-20">
      {/* Use-cases 인트로 — 밴드 없는 plain 블록, 디자인대로 가운데 정렬(밴드형 hero는 Enterprise 전용). */}
      <div className="mx-auto max-w-2xl text-center">
        <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
          {EYEBROW}
        </p>
        <h1 className="mt-3 text-4xl font-extrabold leading-tight tracking-tighter text-ink">
          {u.ucTitle}
        </h1>
        <p className="mt-4 text-md leading-relaxed text-ink-2">{u.ucSub}</p>
      </div>

      {/* Use-case list */}
      <div className="mt-10 flex flex-col gap-4">
        {u.cases.map((c, i) => {
          const icon = CASE_ICONS[i];
          // Pain/Flow/Impact 라벨 — 의미는 단어 텍스트가 전달하고 색은 강조일 뿐(WCAG 1.4.1).
          const cols = [
            { label: u.ucPain, cls: "text-error", body: c.pain },
            { label: u.ucFlow, cls: "text-accent-ink", body: c.flow },
            { label: u.ucImpact, cls: "text-success", body: c.impact },
          ];
          return (
            <Card key={c.title}>
              <div className="flex flex-wrap items-center gap-3">
                {icon ? (
                  <span
                    aria-hidden="true"
                    className="grid size-10 place-items-center rounded-lg bg-accent/10 text-accent"
                  >
                    <svg
                      width="18"
                      height="18"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="1.75"
                    >
                      {icon}
                    </svg>
                  </span>
                ) : null}
                <h2 className="text-lg font-extrabold tracking-snug text-ink">
                  {c.title}
                </h2>
                {/* plan은 비대화형 라벨(가짜 컨트롤 아님) — 우측 정렬. */}
                <Badge className="ml-auto">{c.plan}</Badge>
              </div>

              <div className="mt-4 grid gap-4 md:grid-cols-3">
                {cols.map((col) => (
                  <div key={col.label}>
                    <div
                      className={`text-2xs font-bold uppercase tracking-wide ${col.cls}`}
                    >
                      {col.label}
                    </div>
                    <p className="mt-1.5 text-sm leading-relaxed text-ink-2">
                      {col.body}
                    </p>
                  </div>
                ))}
              </div>
            </Card>
          );
        })}
      </div>
    </main>
  );
}
