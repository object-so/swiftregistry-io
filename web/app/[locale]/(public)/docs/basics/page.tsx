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
    <main className="mx-auto max-w-3xl px-6 py-20 sm:py-24">
      <h1 className="text-3xl font-extrabold tracking-tight text-ink">
        {t.basics.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.basics.sub}</p>

      <div className="mt-10 flex flex-col gap-8">
        {t.basics.sections.map((section) => (
          <section key={section.title} className="flex flex-col gap-2">
            <h2 className="text-md font-bold tracking-snug text-ink">
              {section.title}
            </h2>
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
