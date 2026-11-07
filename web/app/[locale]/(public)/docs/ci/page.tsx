import { DocSectionHeading } from "@/components/DocSectionHeading";
import { DOC_SECTION_IDS } from "@/lib/docs";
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
  return publicMetadata(locale, "/docs/ci", {
    title: `${t.ci.title} — Swift Registry`,
    description: t.ci.sub,
  });
}

export default async function CiPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="min-w-0 w-full">
      <p className="font-mono text-xs font-bold tracking-wider text-accent-ink">CI</p>
      <h1 className="mt-2 text-[clamp(26px,3.2vw,32px)] font-extrabold leading-tight tracking-tight text-ink">
        {t.ci.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.ci.sub}</p>

      <ol className="mt-10 flex flex-col gap-8">
        {t.ci.steps.map((step, index) => (
          <li key={step.title} className="flex flex-col gap-3">
            <DocSectionHeading id={DOC_SECTION_IDS.ci[index]} step={index + 1}>{step.title}</DocSectionHeading>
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
        {t.ci.note}
      </p>

      <div className="mt-8 flex flex-wrap items-center justify-between gap-3 text-sm font-semibold">
        <Link
          href={`/${locale}/docs/xcode`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          ← {t.xcode.title}
        </Link>
        <Link
          href={`/${locale}/docs/troubleshooting`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          {t.troubleshooting.title} →
        </Link>
      </div>
    </main>
  );
}
