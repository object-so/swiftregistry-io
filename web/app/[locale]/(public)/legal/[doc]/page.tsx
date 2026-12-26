import { headers } from "next/headers";
import Link from "next/link";
import { publicMetadata } from "@/lib/seo";
import { getDictionary } from "@/lib/i18n";
import type { Metadata } from "next";
import { publicDocumentMiss } from "@/lib/public-document-miss";
import { LEGAL_DOCS, type LegalDoc, legalPublished, loadLegal } from "@/lib/legal";

// 공개 여부를 요청 시점 환경변수로 판정한다(빌드 시점 고정 방지).
export const dynamic = "force-dynamic";

const isDoc = (value: string): value is LegalDoc => (LEGAL_DOCS as readonly string[]).includes(value);

export async function generateMetadata({ params }: { params: Promise<{ locale: string; doc: string }> }): Promise<Metadata> {
  const { doc, locale } = await params;
  if (!isDoc(doc) || !legalPublished(process.env)) return { robots: { index: false } };
  const t = getDictionary(locale);
  return publicMetadata(locale, `/legal/${doc}`, { title: `${t.legal[doc]} — Swift Registry`, description: t.legal[doc] });
}

export default async function LegalPage({ params }: { params: Promise<{ locale: string; doc: string }> }) {
  const { doc, locale } = await params;
  if (!isDoc(doc) || !legalPublished(process.env)) return publicDocumentMiss(locale, await headers());
  const blocks = await loadLegal(doc, locale);
  const t = getDictionary(locale);
  return (
    <main className="mx-auto max-w-3xl px-6 py-20 text-ink sm:py-24">
      <div className="mb-10 flex flex-wrap gap-2">
        {LEGAL_DOCS.map((item) => (
          <Link
            key={item}
            href={`/${locale}/legal/${item}`}
            aria-current={item === doc ? "page" : undefined}
            className={`rounded-md border px-3.5 py-2 text-sm font-medium ${item === doc ? "border-accent text-accent-ink" : "border-line bg-surface text-ink-2 hover:text-ink"}`}
          >
            {t.legal[item]}
          </Link>
        ))}
      </div>
      {blocks.map((block, i) => {
        switch (block.kind) {
          case "h1":
            return <h1 key={i} className="text-3xl font-extrabold tracking-tight">{block.text}</h1>;
          case "h2":
            return <h2 key={i} className="mt-10 text-xl font-bold">{block.text}</h2>;
          case "note":
            return <p key={i} className="mt-3 text-sm text-ink-2">{block.text}</p>;
          case "p":
            return <p key={i} className="mt-4 leading-relaxed text-ink-2">{block.text}</p>;
          case "ul":
          case "ol": {
            const List = block.kind;
            return (
              <List key={i} className={`mt-4 space-y-1.5 pl-5 text-ink-2 ${block.kind === "ul" ? "list-disc" : "list-decimal"}`}>
                {block.items.map((item) => <li key={item}>{item}</li>)}
              </List>
            );
          }
          case "table":
            return (
              <div key={i} className="mt-4 overflow-x-auto">
                <table className="w-full border-collapse text-sm">
                  <thead>
                    <tr>{block.head.map((h) => <th key={h} className="border-b border-line px-3 py-2 text-left">{h}</th>)}</tr>
                  </thead>
                  <tbody>
                    {block.rows.map((row, r) => (
                      <tr key={r}>{row.map((c, j) => <td key={j} className="border-b border-line px-3 py-2 text-ink-2">{c}</td>)}</tr>
                    ))}
                  </tbody>
                </table>
              </div>
            );
        }
      })}
    </main>
  );
}
