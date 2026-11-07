import type { Metadata } from "next";
import Link from "next/link";
import { Card } from "@/components/Card";
import { getDictionary } from "@/lib/i18n";
import { publicMetadata } from "@/lib/seo";
import type { DocTopic } from "@/lib/docs";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale).docsHome;
  return publicMetadata(locale, "/docs", { title: `${t.title} — Swift Registry`, description: t.intro });
}

export default async function DocsIndex({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  const t = getDictionary(locale), d = t.docsHome;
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
