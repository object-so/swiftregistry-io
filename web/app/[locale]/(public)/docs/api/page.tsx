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
  return publicMetadata(locale, "/docs/api", {
    title: `${t.api.title} — Swift Registry`,
    description: t.api.sub,
  });
}

export default async function ApiPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-3xl px-6 py-20 sm:py-24">
      <h1 className="text-3xl font-extrabold tracking-tight text-ink">
        {t.api.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.api.sub}</p>

      <div className="mt-10 flex flex-col gap-3">
        {t.api.sections.map((section) => (
          <section
            key={section.title}
            className="rounded-lg border border-line bg-surface px-5 py-4"
          >
            <h2 className="break-all font-mono text-sm font-semibold text-ink">
              {section.title}
            </h2>
            <p className="mt-1.5 text-sm leading-relaxed text-ink-2">
              {section.body}
            </p>
          </section>
        ))}
      </div>

      <p className="mt-8 text-sm leading-relaxed text-ink-2">{t.api.note}</p>

      <div className="mt-8 flex flex-wrap items-center justify-between gap-3 text-sm font-semibold">
        <Link
          href={`/${locale}/docs/troubleshooting`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          ← {t.troubleshooting.title}
        </Link>
        <Link
          href={`/${locale}/docs/setup`}
          className="inline-flex items-center gap-1.5 text-accent-ink hover:underline"
        >
          {t.setup.title} →
        </Link>
      </div>
    </main>
  );
}
