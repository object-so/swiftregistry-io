import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { Card } from "@/components/Card";

// eyebrow는 디자인 원문 그대로의 고정 브랜드 라벨 — 로케일 무관이라 i18n에 넣지 않고 상수로 둔다(trust와 동일 관례).
const EYEBROW = "ENTERPRISE";

// 폼 백엔드(라이브 API/인증)는 #222 소관이라 아직 없다. 입력 폼을 렌더하면 죽은 컨트롤이 되므로,
// 오른쪽 카드는 실제 mailto CTA(org 정본 연락처) 하나로 문의를 받는다. enterprise와 동일 상수.
const SALES_MAILTO = "mailto:root@object.so?subject=Swift%20Registry%20Enterprise";
const CTA_PRIMARY =
  "inline-flex items-center justify-center rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/contact-sales", {
    title: `${t.contactSales.csTitle} — Swift Registry`,
    description: t.contactSales.csSub,
  });
}

export default async function ContactSalesPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale).contactSales;

  return (
    <main className="mx-auto max-w-5xl px-6 py-14 sm:py-20">
      <div className="grid items-start gap-12 md:grid-cols-2">
        {/* LEFT — 가치 제안 + GREEN 체크 불릿 */}
        <div>
          <p className="font-mono text-2xs font-bold uppercase tracking-wider text-accent-ink">
            {EYEBROW}
          </p>
          <h1 className="mt-3 text-4xl font-extrabold leading-tight tracking-tighter text-ink">
            {t.csTitle}
          </h1>
          <p className="mt-4 text-md leading-relaxed text-ink-2">{t.csSub}</p>
          <ul className="mt-6 flex flex-col gap-3.5">
            {t.csPoints.map((p) => (
              <li key={p} className="flex items-start gap-3">
                <svg
                  width="18"
                  height="18"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2.2"
                  aria-hidden="true"
                  className="mt-0.5 shrink-0 text-success"
                >
                  <path d="M20 6 9 17l-5-5" />
                </svg>
                <span className="text-sm leading-snug text-ink-2">{p}</span>
              </li>
            ))}
          </ul>
        </div>

        {/* RIGHT — 문의 카드. 폼 백엔드가 없으므로 입력 필드 대신 "무엇을 알려주면 좋은지" 힌트 칩(읽기 전용,
            비상호작용 plain span)과 실제 mailto CTA만 둔다 — 죽은 컨트롤 금지. */}
        <Card>
          <h2 className="text-md font-extrabold tracking-snug text-ink">
            {t.csTopicsLabel}
          </h2>
          {/* ponytail: 칩은 장식용 힌트라 button/link가 아닌 plain span — 클릭 대상이 아님을 시각/시맨틱 모두로. */}
          <div className="mt-4 flex flex-wrap gap-2">
            {t.csTopics.map((c) => (
              <span
                key={c}
                className="rounded-full border border-line-strong px-3 py-1.5 text-xs font-semibold text-ink-2"
              >
                {c}
              </span>
            ))}
          </div>
          <a href={SALES_MAILTO} className={`mt-6 w-full ${CTA_PRIMARY}`}>
            {t.csSubmit}
          </a>
        </Card>
      </div>
    </main>
  );
}
