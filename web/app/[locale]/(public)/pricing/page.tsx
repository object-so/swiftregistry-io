import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { proPrice } from "@/lib/pricing";
import { Card } from "@/components/Card";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/pricing", {
    title: `${t.pricing.title} — Swift Registry`,
    description: t.pricing.sub,
  });
}

export default async function PricingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-[1140px] px-6 pb-20 pt-12">

      <div className="text-center">
        <h1 className="text-[34px] font-extrabold tracking-[-0.035em] text-ink">
          {t.pricing.title}
        </h1>
        <p className="mx-auto mt-3 max-w-[620px] text-[15.5px] leading-relaxed text-ink-2">
          {t.pricing.sub}
        </p>
      </div>

      <div className="mt-8 grid gap-4 lg:grid-cols-3">
        {t.pricing.plans.map((plan) => {
          return (
            <Card key={plan.name} className="flex flex-col rounded-2xl" style={plan.name === "Pro" ? { borderColor: "var(--color-accent)" } : undefined}>
              <h2 className="text-md font-bold tracking-snug text-ink">
                {plan.name}
              </h2>
              <p className="mt-3 flex flex-wrap items-baseline gap-x-1.5 gap-y-1">
                <span className="font-mono text-[32px] font-extrabold tracking-tight text-ink">
                  {proPrice(plan.price)}
                </span>
                {plan.period ? (
                  <span className="text-xs text-ink-3">{plan.period}</span>
                ) : null}
              </p>
              <p className="mt-2 text-sm leading-relaxed text-ink-2">
                {plan.desc}
              </p>
              <Link href={`/${locale}/contact-sales`} className={`mt-5 inline-flex min-h-11 items-center justify-center rounded-[10px] border px-4 py-2.5 text-sm font-semibold transition-colors ${plan.name === "Pro" ? "border-accent bg-accent text-on-accent hover:bg-accent-hover" : "border-line text-ink-2 hover:border-line-strong hover:text-ink"}`}>{plan.cta}</Link>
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
