import { getDictionary, locales } from "@/lib/i18n";
import Link from "next/link";

export default async function LandingPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto flex min-h-screen max-w-3xl flex-col justify-center gap-8 px-6">
      <span className="text-sm font-semibold tracking-wide text-[var(--text-2)]">
        {t.status}
      </span>

      <h1 className="text-5xl font-extrabold tracking-tight sm:text-6xl">
        {t.wordmark}
        <span style={{ color: "var(--accent)" }}>.</span>
      </h1>

      <p className="text-xl leading-relaxed text-[var(--text)]">{t.tagline}</p>
      <p className="text-base leading-relaxed text-[var(--text-2)]">
        {t.description}
      </p>

      <div className="flex flex-wrap gap-3">
        <a
          href="https://github.com/jaemyeong/swiftregistry-io"
          className="rounded-lg px-5 py-2.5 text-sm font-semibold text-white"
          style={{ background: "var(--accent)" }}
        >
          {t.ctaPrimary}
        </a>
        <a
          href="https://github.com/jaemyeong/swiftregistry-io#readme"
          className="rounded-lg border border-[var(--border)] px-5 py-2.5 text-sm font-semibold text-[var(--text-2)]"
        >
          {t.ctaSecondary}
        </a>
      </div>

      <nav className="flex gap-4 text-sm text-[var(--text-2)]">
        {locales.map((l) => (
          <Link
            key={l}
            href={`/${l}`}
            className={l === locale ? "font-bold text-[var(--text)]" : ""}
          >
            {l.toUpperCase()}
          </Link>
        ))}
      </nav>
    </main>
  );
}
