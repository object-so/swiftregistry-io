import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 i18n에 넣지 않고 상수로 둔다.
const EYEBROW = "SECURITY & TRUST";

// 문의 CTA는 죽은 href 없이 전용 /contact-sales 라우트(#231)로 보낸다.
const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";

// 신뢰 항목 아이콘 — GREEN 틴트(bg-success/10 text-success), 장식용(aria-hidden). 번역 대상이
// 아니므로 위치 인덱스로 매핑한다(디자인 ic() 원본 path). 번역만으로 항목이 추가돼도 빈 아이콘
// 상자를 그리지 않도록 렌더 시 가드한다.
const TRUST_ICONS = [
  // shield
  <>
    <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
    <path d="M9 12l2 2 4-4" />
  </>,
  // key
  <>
    <circle cx="7.5" cy="15.5" r="4.5" />
    <path d="M10.5 12.5L20 3M16 7l3 3M14 9l3 3" />
  </>,
  // shield
  <>
    <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
    <path d="M9 12l2 2 4-4" />
  </>,
  // list
  <path
    key="list"
    d="M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"
  />,
];

// 컴플라이언스 배지 점 색 — 디자인 원본(green/yellow/green/green), 장식용(aria-hidden). 상태 의미는
// "컴플라이언스 로드맵" 헤딩 + 라벨 텍스트가 전달하고, 점 색은 강조일 뿐이다(WCAG 1.4.1: 색만으로
// 전달 안 함). 번역 대상이 아니라 위치 인덱스로 매핑하며, 색이 없으면 중립 점으로 폴백한다.
// 컴플라이언스는 "로드맵"(계획) 섹션이다 — green "달성" dot은 미보유 인증을 달성처럼
// 오독시킬 수 있으므로(보안 제품 정직성), 상태를 함의하지 않는 중립 dot으로 둔다.
// 로드맵 헤딩 + 라벨 텍스트가 정보를 전달한다(dot은 aria-hidden 장식).
const BADGE_DOTS = ["bg-ink-3", "bg-ink-3", "bg-ink-3", "bg-ink-3"];

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/trust", {
    title: `${t.trust.trustTitle} — Swift Registry`,
    description: t.trust.trustSub,
  });
}

export default async function TrustPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const dict = getDictionary(locale);
  const t = dict.trust;
  const h = dict.home;
  const items = [
    { title: h.sec1t, desc: h.sec1d }, { title: h.sec2t, desc: h.sec2d },
    { title: h.sec3t, desc: h.sec3d }, { title: h.sec4t, desc: h.sec4d },
  ];

  return (
    <main className="mx-auto max-w-[1000px] px-6 pb-20 pt-14">
      {/* Trust 인트로 — 밴드 없는 plain 블록, 좌측 정렬(밴드형 hero는 Enterprise 전용, 디자인 1607). */}
      <div className="max-w-[660px]">
        <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
          {EYEBROW}
        </p>
        <h1 className="mt-3 text-[clamp(28px,4vw,38px)] font-extrabold leading-[1.2] tracking-[-0.04em] text-ink">
          {t.trustTitle}
        </h1>
        <p className="mt-4 text-base leading-[1.7] text-ink-2">{t.trustSub}</p>
      </div>

      <aside role="note" className="mt-6 rounded-[14px] border border-line bg-surface px-6 py-4">
        <h2 className="text-sm font-bold text-ink">{t.limitTitle}</h2>
        <p className="mt-1 text-sm leading-relaxed text-ink-2">{t.limit}</p>
      </aside>
      <div className="mt-4 flex flex-wrap gap-3">
        <Link href={`/${locale}/docs/quickstart`} className={CTA_PRIMARY}>{t.ctaCli}</Link>
        <a href="#trust-policy" className="inline-flex items-center rounded-[10px] border border-line px-5 py-2.5 text-sm font-semibold text-ink hover:border-line-strong">{t.ctaPolicyDoc}</a>
      </div>

      {/* Trust item — 2열 그리드, GREEN 틴트 아이콘 */}
      <section id="trust-policy" aria-label={h.secTitle} tabIndex={-1} className="mt-10 grid scroll-mt-24 gap-4 md:grid-cols-2">
        {items.map((it, i) => {
          const icon = TRUST_ICONS[i];
          return (
            <Card key={it.title} className="rounded-[14px]">
              {icon ? (
                <span
                  aria-hidden="true"
                  className="grid size-[38px] place-items-center rounded-[10px] bg-success/10 text-success"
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
              <h2 className="mt-3.5 text-base font-bold text-ink">
                {it.title}
              </h2>
              <p className="mt-[7px] text-[13.5px] leading-[1.65] text-ink-2">
                {it.desc}
              </p>
            </Card>
          );
        })}
      </section>

      <Card className="mt-6 rounded-[14px]">
        <h2 className="text-base font-bold text-ink">{t.whyTitle}</h2>
        <p className="mt-2 text-sm leading-relaxed text-ink-2">{t.whyLong}</p>
        <h3 className="mt-4 text-xs font-bold text-ink-2">{t.refTitle}</h3>
        <ul className="mt-2 divide-y divide-line">
          {t.refs.map(ref => <li key={ref.url} className="py-4">
            <a href={ref.url} className="text-sm font-semibold text-accent-ink underline">{ref.title}</a>
            <p className="mt-1 text-xs text-ink-3">{ref.dates}</p>
            <p className="mt-2 text-sm leading-relaxed text-ink-2">{ref.d}</p>
          </li>)}
        </ul>
        <p className="mt-2 text-xs leading-relaxed text-ink-3">{t.refNote}</p>
      </Card>

      {/* 컴플라이언스 로드맵 — 배지는 중립 라벨 + 장식용 점. Badge 컴포넌트는 점 색을 라벨 색(bg-current)에
          묶으므로 디자인(중립 라벨 + 독립 점)과 달라 여기선 로컬 pill을 쓴다(Card는 그대로 재사용). */}
      <Card className="mt-6">
        <h2 className="text-md font-extrabold tracking-snug text-ink">
          {t.complianceTitle}
        </h2>
        <p className="mt-2 text-sm text-ink-2">{t.complianceNote}</p>
        <div className="mt-4 flex flex-wrap gap-2.5">
          {t.badges.map((b, i) => (
            <span
              key={b.label}
              className="inline-flex items-center gap-2 rounded-lg border border-line-strong px-3.5 py-2 text-xs font-semibold text-ink-2"
            >
              <span
                aria-hidden="true"
                className={`size-1.5 rounded-full ${BADGE_DOTS[i] ?? "bg-ink-3"}`}
              />
              {b.label}
            </span>
          ))}
        </div>
      </Card>

      {/* 문의 CTA — 가운데 정렬 카드, 전용 /contact-sales 라우트 + 접근 가능한 이름 */}
      <Card className="mt-6 text-center">
        <h2 className="text-lg font-extrabold tracking-snug text-ink">
          {t.contactTitle}
        </h2>
        <p className="mx-auto mt-2 max-w-xl text-sm leading-relaxed text-ink-2">
          {t.contactSub}
        </p>
        <Link
          href={`/${locale}/contact-sales`}
          className={`mt-4 ${CTA_PRIMARY}`}
        >
          {t.contactCta}
        </Link>
      </Card>
    </main>
  );
}
