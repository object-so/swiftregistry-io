import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { appHref } from "@/lib/urls";
import { Card } from "@/components/Card";

const REPO_URL = "https://github.com/jaemyeong/swiftregistry-io";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return {
    title: `${t.pricing.title} — Swift Registry`,
    description: t.pricing.sub,
  };
}

export default async function PricingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-6xl px-6 py-20 sm:py-24">
      {/* 중앙 정렬 헤더 — 디자인 정합. 카피는 기존 정직 문구 유지(무료 베타·엔터프라이즈 준비 중). */}
      <div className="text-center">
        <h1 className="text-4xl font-extrabold tracking-tight text-ink">
          {t.pricing.title}
        </h1>
        <p className="mx-auto mt-3 max-w-xl text-md leading-relaxed text-ink-2">
          {t.pricing.sub}
        </p>
      </div>

      <div className="mt-12 grid gap-4 lg:grid-cols-3">
        {t.pricing.plans.map((plan, index) => {
          // 첫 플랜(Cloud)만 지금 가입 가능 — CTA를 app 가입으로, 나머지는 저장소 문의로.
          const available = index === 0;
          return (
            <Card key={plan.name} className="flex flex-col">
              <h2 className="text-md font-bold tracking-snug text-ink">
                {plan.name}
              </h2>
              <p className="mt-3 flex items-baseline gap-1.5">
                <span className="font-mono text-3xl font-extrabold tracking-tight text-ink">
                  {plan.price}
                </span>
                {plan.period ? (
                  <span className="text-sm text-ink-3">{plan.period}</span>
                ) : null}
              </p>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">
                {plan.desc}
              </p>
              <a
                href={available ? appHref(`/${locale}/signup`) : `${REPO_URL}/issues`}
                className={
                  available
                    ? "mt-5 inline-flex justify-center rounded-lg bg-accent px-4 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
                    : "mt-5 inline-flex justify-center rounded-lg border border-line px-4 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
                }
              >
                {plan.cta}
              </a>
              <ul className="mt-5 flex flex-col gap-2.5 text-sm text-ink-2">
                {plan.features.map((feature) => (
                  <li key={feature} className="flex items-start gap-2">
                    {/* 장식 체크마크(항목 텍스트가 의미 전달) — light 대비 위해 accent-ink. */}
                    <svg
                      width="15"
                      height="15"
                      viewBox="0 0 24 24"
                      fill="none"
                      stroke="currentColor"
                      strokeWidth="2.4"
                      aria-hidden="true"
                      className="mt-0.5 shrink-0 text-accent-ink"
                    >
                      <path d="M20 6 9 17l-5-5" />
                    </svg>
                    {feature}
                  </li>
                ))}
              </ul>
            </Card>
          );
        })}
      </div>
    </main>
  );
}
