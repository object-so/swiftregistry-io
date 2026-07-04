import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 i18n에 넣지 않고 상수로 둔다.
const EYEBROW = "SECURITY & TRUST";

// 이 페이지가 겨냥하는 제한된 네트워크에서는 github.com이 차단될 수 있고 /contact-sales 라우트는
// 아직 없으므로, 보안/영업 문의 CTA는 죽은 href 없이 메일 채널(org 정본 연락처)로 보낸다.
// enterprise/page.tsx와 동일한 상수 — 문의 채널이 하나뿐이라 페이지별 상수로 둔다(공유 모듈 미도입).
const SALES_MAILTO = "mailto:root@object.so?subject=Swift%20Registry%20Enterprise";
const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";

// ponytail: 이 라우트는 아직 Header 상단 내비에 연결하지 않는다(디자인상 trust는 top-nav 항목이
// 아니며, 교차 링크는 이후 슬라이스에서 footer/cross-link로 추가). 의도된 미연결이지 버그가 아니다.

// 신뢰 항목 아이콘 — GREEN 틴트(bg-success/10 text-success), 장식용(aria-hidden). 번역 대상이
// 아니므로 위치 인덱스로 매핑한다(디자인 ic() 원본 path). 번역만으로 항목이 추가돼도 빈 아이콘
// 상자를 그리지 않도록 렌더 시 가드한다.
const TRUST_ICONS = [
  // shield
  <>
    <path d="M12 3l8 3v5c0 5-3.5 8.5-8 10-4.5-1.5-8-5-8-10V6z" />
    <path d="M9 12l2 2 4-4" />
  </>,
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
  // gear
  <>
    <circle cx="12" cy="12" r="3" />
    <path d="M19.4 15a1.6 1.6 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.6 1.6 0 0 0-2.7 1.1V21a2 2 0 1 1-4 0v-.1A1.6 1.6 0 0 0 7 19.4a1.6 1.6 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.6 1.6 0 0 0-1.1-2.7H1a2 2 0 1 1 0-4h.1A1.6 1.6 0 0 0 2.6 7a1.6 1.6 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.6 1.6 0 0 0 2.7-1.1V1a2 2 0 1 1 4 0v.1A1.6 1.6 0 0 0 17 2.6a1.6 1.6 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.6 1.6 0 0 0 1.1 2.7H23a2 2 0 1 1 0 4h-.1a1.6 1.6 0 0 0-1.5 1z" />
  </>,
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
  return {
    title: `${t.trust.trustTitle} — Swift Registry`,
    description: t.trust.trustSub,
  };
}

export default async function TrustPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).trust;

  return (
    <main className="mx-auto max-w-5xl px-6 py-14 sm:py-20">
      {/* Trust 인트로 — 밴드 없는 plain 블록, 좌측 정렬(밴드형 hero는 Enterprise 전용, 디자인 1607). */}
      <div className="max-w-2xl">
        <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
          {EYEBROW}
        </p>
        <h1 className="mt-3 text-4xl font-extrabold leading-tight tracking-tighter text-ink">
          {t.trustTitle}
        </h1>
        <p className="mt-4 text-md leading-relaxed text-ink-2">{t.trustSub}</p>
      </div>

      {/* Trust item — 2열 그리드, GREEN 틴트 아이콘 */}
      <div className="mt-10 grid gap-4 md:grid-cols-2">
        {t.items.map((it, i) => {
          const icon = TRUST_ICONS[i];
          return (
            <Card key={it.title}>
              {icon ? (
                <span
                  aria-hidden="true"
                  className="grid size-10 place-items-center rounded-lg bg-success/10 text-success"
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
              <h2 className="mt-3.5 text-md font-extrabold tracking-snug text-ink">
                {it.title}
              </h2>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">
                {it.desc}
              </p>
            </Card>
          );
        })}
      </div>

      {/* 컴플라이언스 로드맵 — 배지는 중립 라벨 + 장식용 점. Badge 컴포넌트는 점 색을 라벨 색(bg-current)에
          묶으므로 디자인(중립 라벨 + 독립 점)과 달라 여기선 로컬 pill을 쓴다(Card는 그대로 재사용). */}
      <Card className="mt-6">
        <h2 className="text-md font-extrabold tracking-snug text-ink">
          {t.complianceTitle}
        </h2>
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

      {/* 보안 검토 문의 CTA — 가운데 정렬 카드, 실제 mailto href + 접근 가능한 이름 */}
      <Card className="mt-6 text-center">
        <h2 className="text-lg font-extrabold tracking-snug text-ink">
          {t.contactTitle}
        </h2>
        <p className="mx-auto mt-2 max-w-xl text-sm leading-relaxed text-ink-2">
          {t.contactSub}
        </p>
        <a href={SALES_MAILTO} className={`mt-4 ${CTA_PRIMARY}`}>
          {t.contactCta}
        </a>
      </Card>
    </main>
  );
}
