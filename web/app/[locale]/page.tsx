import { getDictionary } from "@/lib/i18n";

const REPO_URL = "https://github.com/jaemyeong/swiftregistry-io";

export default async function LandingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto flex max-w-6xl flex-col gap-7 px-6 py-24 sm:py-32">
      <span className="text-2xs font-semibold uppercase tracking-wider text-accent">
        {t.hero.eyebrow}
      </span>

      <h1 className="max-w-3xl text-5xl font-extrabold leading-none tracking-tighter text-ink sm:text-6xl">
        {t.wordmark}
        <span className="text-accent">.</span>
      </h1>

      <p className="max-w-2xl text-xl leading-snug text-ink">{t.tagline}</p>
      <p className="max-w-2xl text-md leading-relaxed text-ink-2">
        {t.description}
      </p>

      <div className="mt-2 flex flex-wrap gap-3">
        {/* 대시보드/문서 라우트(#67·#69)가 생기기 전까지 현재 작동하는 저장소/README를 가리킨다. */}
        <a
          href={REPO_URL}
          className="rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
        >
          {t.hero.primary}
        </a>
        <a
          href={`${REPO_URL}#readme`}
          className="rounded-lg border border-line px-5 py-3 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
        >
          {t.hero.secondary}
        </a>
      </div>
    </main>
  );
}
