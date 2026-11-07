import { publicMetadata } from "@/lib/seo";
import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return publicMetadata(locale, "/faq", { title: `${t.faq.title} — Swift Registry`, description: t.tagline });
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
      <p className="mt-2.5 text-md leading-relaxed text-ink-2">{t.faq.sub}</p>

      {/* 네이티브 details/summary — JS 없이 접이식·키보드 조작·스크린리더 지원(디자인의 JS 토글보다 접근성 우수). */}
      <div className="mt-6 flex flex-col gap-2.5">
        {t.faq.items.map((item) => (
          <details
            key={item.q}
            className="group overflow-hidden rounded-xl border border-line bg-surface"
          >
            <summary className="flex cursor-pointer list-none items-center gap-3.5 px-5 py-4 [&::-webkit-details-marker]:hidden">
              <span className="flex-1 text-md font-semibold leading-snug text-ink">
                {item.q}
              </span>
              {/* +/− 부호로 열림 상태를 텍스트로 표시(색 외 신호). 상태는 details[open]이 스크린리더에 전달하므로 부호는 aria-hidden. */}
              <span
                aria-hidden="true"
                className="shrink-0 font-mono text-xl leading-none text-accent-ink"
              >
                <span className="group-open:hidden">+</span>
                <span className="hidden group-open:inline">−</span>
              </span>
            </summary>
            <p className="px-5 pb-5 text-sm leading-relaxed text-ink-2">
              {item.a}
            </p>
          </details>
        ))}
      </div>
    </main>
  );
}
