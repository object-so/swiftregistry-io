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
  return publicMetadata(locale, "/docs/basics", {
    title: `${t.basics.title} — Swift Registry`,
    description: t.basics.sub,
  });
}

export default async function BasicsPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="min-w-0 w-full">
      <p className="font-mono text-xs font-bold tracking-wider text-accent-ink">BASICS</p>
      <h1 className="mt-2 text-[clamp(26px,3.2vw,32px)] font-extrabold leading-tight tracking-tight text-ink">
        {t.basics.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.basics.sub}</p>

      <div className="mt-10 flex flex-col gap-8">
        {t.basics.sections.map((section, index) => (
          <section key={section.title} className="flex flex-col gap-2">
            <DocSectionHeading id={DOC_SECTION_IDS.basics[index]}>{section.title}</DocSectionHeading>
            <p className="text-sm leading-relaxed text-ink-2">{section.body}</p>
          </section>
        ))}
      </div>

      <p className="mt-10 rounded-lg border border-line bg-surface px-5 py-4 text-sm leading-relaxed text-ink-2">
        {t.basics.note}
      </p>

      <Link
        href={`/${locale}/docs/quickstart`}
        className="mt-8 inline-flex items-center gap-1.5 text-sm font-semibold text-accent-ink hover:underline"
      >
        {t.quickstart.title} →
      </Link>
    </main>
  );
}
