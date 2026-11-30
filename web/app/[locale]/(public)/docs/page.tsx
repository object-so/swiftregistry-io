import type { Metadata } from "next";
import Link from "next/link";
import { Card } from "@/components/Card";
import { getDictionary } from "@/lib/i18n";
import { publicMetadata } from "@/lib/seo";
import { searchDocs, type DocTopic } from "@/lib/docs";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).docsHome;
  return publicMetadata(locale, "/docs", { title: `${t.title} — Swift Registry`, description: t.intro });
}

const searchLabels = {
  ko: { label: "문서 검색", submit: "검색", results: "검색 결과", empty: "일치하는 문서가 없습니다." },
  en: { label: "Search documentation", submit: "Search", results: "Search results", empty: "No matching documentation." },
  ja: { label: "ドキュメントを検索", submit: "検索", results: "検索結果", empty: "一致するドキュメントはありません。" },
} as const;

export default async function DocsIndex({ params, searchParams }: {
  params: Promise<{ locale: string }>;
  searchParams?: Promise<{ q?: string | string[] }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale), d = t.docsHome;
  const labels = searchLabels[locale as keyof typeof searchLabels] ?? searchLabels.en;
  const input = (await searchParams)?.q;
  const query = typeof input === "string" ? input.slice(0, 200).trim() : "";
  const results = searchDocs(t, query);
  const topic = (key: DocTopic) => ({ title: t[key].title, path: `/docs/${key}` });
  const groups = [
    { title: d.start, items: [topic("setup"), topic("quickstart"), topic("basics")] },
    { title: d.operate, items: [topic("migration"), topic("xcode"), topic("ci"), topic("api"), topic("troubleshooting")] },
    { title: d.tools, items: [{ title: d.developerTools, path: "/docs/setup#developer-tools" }] },
    { title: d.security, items: [{ title: d.securityLink, path: "/trust" }] },
  ];
  return <main className="mx-auto w-full max-w-[880px] space-y-6 sm:px-6 sm:pt-3.5">
    <div className="flex flex-col gap-2">
      <p className="font-mono text-xs font-bold tracking-wider text-accent-ink">DOCS</p>
      <h1 className="text-[clamp(24px,3.6vw,30px)] font-extrabold leading-tight tracking-tight">{d.title}</h1>
      <p className="max-w-[680px] text-[14.5px] leading-relaxed text-ink-2">{d.intro}</p>
    </div>
    <Card className="rounded-[14px]">
      <form method="get" action={`/${locale}/docs`} role="search">
        <label htmlFor="docs-query" className="block text-sm font-semibold">{labels.label}</label>
        <div className="mt-2 flex gap-2">
          <input id="docs-query" name="q" type="search" defaultValue={query} maxLength={200}
            className="min-h-11 min-w-0 flex-1 rounded-lg border border-line bg-surface px-3 text-sm text-ink" />
          <button type="submit" className="min-h-11 rounded-lg border border-line px-3 text-sm font-semibold text-accent-ink">
            {labels.submit}
          </button>
        </div>
      </form>
      {query && <section aria-labelledby="docs-results" className="mt-4 border-t border-line pt-4">
        <h2 id="docs-results" className="text-sm font-bold">{labels.results}</h2>
        {results.length ? <ul className="mt-2 divide-y divide-line">
          {results.map(({ topic, document, title, fragment }) => {
            const href = `/${locale}/docs/${topic}${fragment ? `#${fragment}` : ""}`;
            return <li key={href}>
              <Link href={href} className="block min-h-11 py-2 text-sm text-ink hover:underline">
                <span className="block font-semibold">{title}</span>
                {title !== document && <span className="block text-xs text-ink-3">{document}</span>}
              </Link>
            </li>;
          })}
        </ul> : <p className="mt-2 text-sm text-ink-2">{labels.empty}</p>}
      </section>}
    </Card>
    {groups.map(group => <Card key={group.title} className="rounded-[14px]">
      <h2 className="text-[15px] font-bold">{group.title}</h2>
      <ul className="mt-3 border-t border-line divide-y divide-line">
        {group.items.map(item => <li key={item.path}>
          <Link href={`/${locale}${item.path}`} className="group flex min-h-16 items-center justify-between gap-3 py-3 text-ink">
            <span className="min-w-0"><span className="block text-sm font-semibold group-hover:underline">{item.title}</span><span className="mt-0.5 block break-all text-xs text-ink-3">{item.path.slice(1)}</span></span>
            <span aria-hidden="true" className="shrink-0 text-ink-3">→</span>
          </Link>
        </li>)}
      </ul>
    </Card>)}
  </main>;
}
