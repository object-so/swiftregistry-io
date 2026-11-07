import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { CodeBlock } from "@/components/CodeBlock";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/docs/xcode", {
    title: `${t.xcode.title} — Swift Registry`,
    description: t.xcode.sub,
  });
}

export default async function XcodePage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-3xl px-6 py-20 sm:py-24">
      <h1 className="text-3xl font-extrabold tracking-tight text-ink">
        {t.xcode.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.xcode.sub}</p>

      <ol className="mt-10 flex flex-col gap-8">
        {t.xcode.steps.map((step, index) => (
          <li key={step.title} className="flex flex-col gap-3">
            <h2 className="flex items-center gap-3 text-md font-bold tracking-snug text-ink">
              <span
                aria-hidden="true"
                className="grid size-7 shrink-0 place-items-center rounded-full border border-line text-sm font-semibold text-accent-ink"
              >
                {index + 1}
              </span>
              {step.title}
            </h2>
            <p className="text-sm leading-relaxed text-ink-2">{step.body}</p>
            <CodeBlock
              code={step.code}
              language={step.lang}
              copyLabel={t.codeBlock.copy}
              copiedLabel={t.codeBlock.copied}
              failedLabel={t.codeBlock.failed}
              regionLabel={t.codeBlock.region}
            />
          </li>
        ))}
      </ol>

      <p className="mt-10 rounded-lg border border-line bg-surface px-5 py-4 text-sm leading-relaxed text-ink-2">
        {t.xcode.note}
      </p>

      <div className="mt-8 flex flex-wrap items-center justify-between gap-3 text-sm font-semibold">
        <Link
          href={`/${locale}/docs/migration`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          ← {t.migration.title}
        </Link>
        <Link
          href={`/${locale}/docs/ci`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          {t.ci.title} →
        </Link>
      </div>
    </main>
  );
}
