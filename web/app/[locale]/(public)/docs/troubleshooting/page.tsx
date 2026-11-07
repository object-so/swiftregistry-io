import { DocSectionHeading } from "@/components/DocSectionHeading";
import { DOC_SECTION_IDS } from "@/lib/docs";
import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/docs/troubleshooting", {
    title: `${t.troubleshooting.title} — Swift Registry`,
    description: t.troubleshooting.sub,
  });
}

export default async function TroubleshootingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="min-w-0 w-full">
      <p className="font-mono text-xs font-bold tracking-wider text-accent-ink">TROUBLESHOOTING</p>
      <h1 className="mt-2 text-[clamp(26px,3.2vw,32px)] font-extrabold leading-tight tracking-tight text-ink">
        {t.troubleshooting.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">
        {t.troubleshooting.sub}
      </p>

      <div className="mt-10 flex flex-col gap-6">
        {t.troubleshooting.sections.map((section, index) => (
          <section
            key={section.title}
            className="flex flex-col gap-2 rounded-lg border border-line bg-surface px-5 py-4"
          >
            <DocSectionHeading id={DOC_SECTION_IDS.troubleshooting[index]}>{section.title}</DocSectionHeading>
            <p className="text-sm leading-relaxed text-ink-2">{section.body}</p>
          </section>
        ))}
      </div>

      <p className="mt-8 text-sm leading-relaxed text-ink-2">
        {t.troubleshooting.note}
      </p>

      <div className="mt-8 flex flex-wrap items-center justify-between gap-3 text-sm font-semibold">
        <Link
          href={`/${locale}/docs/ci`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          ← {t.ci.title}
        </Link>
        <Link
          href={`/${locale}/docs/api`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          {t.api.title} →
        </Link>
      </div>
    </main>
  );
}
