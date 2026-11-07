import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 i18n에 넣지 않고 상수로 둔다.
const EYEBROW = "PRODUCT";

// 모듈 아이콘 — 장식용(aria-hidden), 번역 대상이 아니므로 위치 인덱스로 매핑한다(디자인 ic() 원본 path).
// 번역만으로 모듈이 추가돼도 빈 아이콘 상자를 그리지 않도록 렌더 시 가드한다.
const MODULE_ICONS = [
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
  // chart
  <>
    <path d="M3 3v18h18" />
    <path d="M7 14l4-4 3 3 5-6" />
  </>,
  // shield
  <>
    <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
    <path d="M9 12l2 2 4-4" />
  </>,
  // box
  <>
    <path d="M21 8l-9-5-9 5v8l9 5 9-5z" />
    <path d="M3 8l9 5 9-5M12 13v8" />
  </>,
  // plug
  <path key="plug" d="M9 2v6M15 2v6M6 8h12v3a6 6 0 0 1-12 0zM12 17v5" />,
  // users
  <path
    key="users"
    d="M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2M9 11a4 4 0 1 0 0-8 4 4 0 0 0 0 8M23 21v-2a4 4 0 0 0-3-3.87M16 3.13A4 4 0 0 1 16 11"
  />,
];

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/product", {
    title: `${t.product.prodTitle} — Swift Registry`,
    description: t.product.prodSub,
  });
}

export default async function ProductPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const p = getDictionary(locale).product;
  // learn-more는 실제 문서 라우트로 — /docs 는 quickstart로 리다이렉트하는 실존 경로다(죽은 href 없음).
  const docsHref = `/${locale}/docs`;

  return (
    <main className="mx-auto max-w-[1100px] px-6 pb-20 pt-14">
      {/* Product 인트로 — 밴드 없는 plain 블록(밴드형 hero는 Enterprise 전용, 디자인 1573) */}
      <div className="max-w-[680px]">
        <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
          {EYEBROW}
        </p>
        <h1 className="mt-3 text-[clamp(28px,4.2vw,40px)] font-extrabold leading-[1.18] tracking-[-0.04em] text-ink">
          {p.prodTitle}
        </h1>
        <p className="mt-4 text-md leading-relaxed text-ink-2">
          {p.prodSub}
        </p>
      </div>

      {/* Module list */}
      <div className="mt-10 flex flex-col gap-[18px]">
        {p.modules.map((m, i) => {
          const icon = MODULE_ICONS[i];
          return (
            <Card
              key={m.title}
              className="grid items-center gap-7 rounded-2xl md:grid-cols-[minmax(0,1.1fr)_minmax(0,1fr)] md:p-7"
            >
              <div>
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
                <h2 className="mt-3.5 text-xl font-extrabold tracking-tight text-ink">
                  {m.title}
                </h2>
                <p className="mt-2 text-sm leading-relaxed text-ink-2">
                  {m.desc}
                </p>
                <Link
                  href={docsHref}
                  className="mt-3 inline-block text-sm font-bold text-accent-ink transition-colors hover:text-accent"
                >
                  {p.prodLearn}
                  <span aria-hidden="true"> →</span>
                </Link>
              </div>
              {/* 스크린샷 자리 — 실제 이미지 에셋이 없으므로 정직한 플레이스홀더 박스(모노 캡션)로 둔다. */}
              <div className="grid min-h-[150px] place-items-center rounded-lg border border-line bg-canvas p-4 text-center font-mono text-xs text-ink-3">
                {m.shot}
              </div>
            </Card>
          );
        })}
      </div>
    </main>
  );
}
