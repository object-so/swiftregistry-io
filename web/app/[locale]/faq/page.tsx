import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.faq.title} — Swift Registry`, description: t.tagline };
}

export default async function FaqPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-3xl px-6 py-20 sm:py-24">
      <h1 className="text-3xl font-extrabold tracking-tight text-ink">
        {t.faq.title}
      </h1>

      {/* 네이티브 details/summary — JS 없이 접이식·키보드 조작·스크린리더 지원을 얻는다. */}
      <div className="mt-10 flex flex-col gap-3">
        {t.faq.items.map((item) => (
          <details
            key={item.q}
            className="group rounded-lg border border-line bg-surface"
          >
            <summary className="cursor-pointer list-none px-5 py-4 text-md font-semibold text-ink transition-colors hover:text-accent-ink [&::-webkit-details-marker]:hidden">
              <span
                aria-hidden="true"
                className="mr-3 inline-block text-ink-3 transition-transform group-open:rotate-90"
              >
                ›
              </span>
              {item.q}
            </summary>
            <p className="border-t border-line px-5 py-4 text-sm leading-relaxed text-ink-2">
              {item.a}
            </p>
          </details>
        ))}
      </div>
    </main>
  );
}
