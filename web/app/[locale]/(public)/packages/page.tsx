import type { Metadata } from "next";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { publicPackages } from "@/lib/api/mock";
import { MockDataNotice } from "@/components/MockDataNotice";

const PAGE_SIZE = 6;

/// searchParams 값은 키가 반복되면 string[]가 된다 — 첫 값만 취해 string으로 정규화한다
/// (안 하면 q.trim() 등에서 TypeError→500).
function first(v: string | string[] | undefined): string {
  return Array.isArray(v) ? (v[0] ?? "") : (v ?? "");
}

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  // The catalogue is explicitly a demo until the real search source is connected (#577/P4).
  return { title: `${t.packages.title} — Swift Registry`, description: t.packages.sub, robots: { index: false, follow: true } };
}

// 검색·페이지네이션은 URL 쿼리(?q,?page)로 SSR — GET 폼·링크라 JS 없이 동작하고 공유 가능.
export default async function PackagesPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const { locale } = await params;
  const sp = await searchParams;
  const q = first(sp.q);
  const page = first(sp.page) || "1";
  const t = getDictionary(locale);

  const query = q.trim().toLowerCase();
  const filtered = query
    ? publicPackages.filter((p) =>
        `${p.scope}.${p.name} ${p.summary}`.toLowerCase().includes(query),
      )
    : publicPackages;

  const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const current = Math.min(Math.max(1, Number.parseInt(page, 10) || 1), totalPages);
  const shown = filtered.slice((current - 1) * PAGE_SIZE, current * PAGE_SIZE);

  const pageHref = (n: number) =>
    `/${locale}/packages?${new URLSearchParams({ ...(q ? { q } : {}), page: String(n) })}`;

  return (
    <main className="mx-auto max-w-[1100px] px-6 pb-20 pt-12">
      <h1 className="text-3xl font-extrabold tracking-tight text-ink">
        {t.packages.title}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{t.packages.sub}</p>

      <div className="mt-6">
        <MockDataNotice text={t.packages.mockNotice} />
      </div>

      <form method="get" className="mt-6">
        <label htmlFor="q" className="sr-only">
          {t.packages.search}
        </label>
        <input
          id="q"
          name="q"
          type="search"
          defaultValue={q}
          placeholder={t.packages.search}
          className="h-[50px] w-full rounded-xl border border-line bg-surface px-4 font-mono text-sm text-ink placeholder:text-ink-3 focus:border-line-strong focus:outline-none"
        />
      </form>

      <p className="mt-6 text-2xs tabular-nums text-ink-3">
        {t.packages.count.replace("{n}", filtered.length.toLocaleString(locale))}
      </p>

      {shown.length === 0 ? (
        <p className="mt-10 text-sm text-ink-2">{t.packages.empty}</p>
      ) : (
        <ul className="mt-4 grid gap-4 sm:grid-cols-2">
          {shown.map((p) => (
            <li key={`${p.scope}.${p.name}`}>
              <Link
                href={`/${locale}/packages/${p.scope}/${p.name}`}
                className="block h-full min-w-0 rounded-[14px] border border-line bg-surface p-5 transition-colors hover:border-line-strong"
              >
                <div className="flex items-baseline justify-between gap-3">
                  <h2 className="min-w-0 break-words font-mono text-sm font-bold text-ink">
                    <span className="text-ink-3">{p.scope}.</span>
                    {p.name}
                  </h2>
                  <span className="shrink-0 text-2xs tabular-nums text-ink-3">
                    {t.packages.latest} {p.latestVersion}
                  </span>
                </div>
                <p className="mt-2 line-clamp-2 text-sm leading-relaxed text-ink-2">
                  {p.summary}
                </p>
                <p className="mt-3 text-2xs tabular-nums text-ink-3">
                  {p.downloads30d.toLocaleString(locale)} · {t.packages.downloads}
                </p>
              </Link>
            </li>
          ))}
        </ul>
      )}

      {totalPages > 1 ? (
        <nav
          className="mt-10 flex items-center justify-between text-sm"
          aria-label={t.packages.page}
        >
          {current > 1 ? (
            <Link
              href={pageHref(current - 1)}
              className="rounded-lg border border-line px-3 py-1.5 font-semibold text-ink-2 hover:text-ink"
            >
              ← {t.packages.prev}
            </Link>
          ) : (
            <span />
          )}
          <span className="tabular-nums text-ink-3">
            {t.packages.page} {current} / {totalPages}
          </span>
          {current < totalPages ? (
            <Link
              href={pageHref(current + 1)}
              className="rounded-lg border border-line px-3 py-1.5 font-semibold text-ink-2 hover:text-ink"
            >
              {t.packages.next} →
            </Link>
          ) : (
            <span />
          )}
        </nav>
      ) : null}
    </main>
  );
}
