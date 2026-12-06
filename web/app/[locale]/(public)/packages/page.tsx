import type { Metadata } from "next";
import { headers } from "next/headers";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { getPublicPackages } from "@/lib/api/release-document";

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

  const query = q.trim();
  const clientIP = (await headers()).get("x-forwarded-for");
  const requested = Math.min(Math.max(1, Number.parseInt(page, 10) || 1), Math.floor(Number.MAX_SAFE_INTEGER / PAGE_SIZE));
  const pageCount = (total: number) => Math.max(1, Math.ceil(total / PAGE_SIZE));
  const loadPage = (pageNumber: number) => getPublicPackages(query, PAGE_SIZE, (pageNumber - 1) * PAGE_SIZE, locale, clientIP);
  let current = requested;
  let result = await loadPage(current);
  if (result.kind === "found" && result.total > 0 && current > pageCount(result.total)) {
    current = pageCount(result.total);
    result = await loadPage(current);
    if (result.kind === "found" && result.total > 0 && current > pageCount(result.total)) {
      // Packages changed while correcting the page. Page one remains valid without another clamp.
      current = 1;
      result = await loadPage(current);
    }
  }
  const totalPages = result.kind === "found" ? pageCount(result.total) : 1;
  const shown = result.kind === "found" ? result.packages : [];

  const pageHref = (n: number) =>
    `/${locale}/packages?${new URLSearchParams({ ...(q ? { q } : {}), page: String(n) })}`;

  return (
    <main className="mx-auto max-w-[1100px] px-6 pb-20 pt-12">
      <h1 className="text-[32px] font-extrabold leading-[1.25] tracking-[-0.035em] text-ink">
        {t.packages.title}
      </h1>
      <p className="mt-2.5 text-[15px] leading-relaxed text-ink-2">{t.packages.sub}</p>

      <form method="get" className="relative mt-6">
        <label htmlFor="q" className="sr-only">
          {t.packages.search}
        </label>
        <svg aria-hidden="true" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75"
          className="pointer-events-none absolute left-4 top-1/2 -translate-y-1/2 text-ink-3"><circle cx="11" cy="11" r="7" /><path d="m21 21-4-4" /></svg>
        <input
          id="q"
          name="q"
          type="search"
          defaultValue={q}
          placeholder={t.packages.search}
          className="h-[50px] w-full rounded-xl border border-line bg-surface pl-11 pr-4 font-mono text-sm text-ink placeholder:text-ink-3 focus:border-line-strong focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent"
        />
      </form>

      {result.kind === "found" && <p className="mt-2.5 text-[13px] tabular-nums text-ink-3">
        {t.packages.count.replace("{n}", result.total.toLocaleString(locale))}
      </p>}

      {result.kind !== "found" ? (
        <p role="alert" className="mt-10 rounded-[14px] border border-line bg-surface p-8 text-ink-2">
          {t.packages.searchErrors[result.kind]}
        </p>
      ) : shown.length === 0 ? (
        <div className="mt-10 rounded-[14px] border border-dashed border-line-strong bg-surface p-8 text-center sm:p-14">
          <p className="text-[17px] font-bold text-ink">{t.packages.empty}</p>
          <p className="mt-2 text-sm text-ink-3">{t.packages.emptyHint}</p>
        </div>
      ) : (
        <ul className="mt-3.5 grid gap-3.5 sm:grid-cols-2">
          {shown.map((p) => (
            <li key={`${p.scope}.${p.name}`}>
              <Link
                href={`/${locale}/packages/${p.scope}/${p.name}`}
                className="block h-full min-w-0 rounded-[14px] border border-line bg-surface p-6 transition-colors hover:border-line-strong"
              >
                  <h2 className="min-w-0 break-words font-mono text-[15px] font-semibold text-ink">
                    <span>{p.scope}.</span>
                    {p.name}
                  </h2>
                {p.summary && <p className="mt-2.5 line-clamp-2 text-[13.5px] leading-[1.55] text-ink-2">
                  {p.summary}
                </p>}
                {p.latestVersion && <div className="mt-3.5 flex flex-wrap items-center gap-3.5 border-t border-line pt-3.5 text-[12.5px] tabular-nums text-ink-3">
                  <span className="font-mono text-ink-2">{t.packages.latest} {p.latestVersion}</span>
                </div>}
              </Link>
            </li>
          ))}
        </ul>
      )}

      {result.kind === "found" && totalPages > 1 ? (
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
