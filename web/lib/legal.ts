import { readFile } from "node:fs/promises";
import path from "node:path";
import { isLocale } from "./i18n";

export const LEGAL_DOCS = ["terms", "privacy", "refund"] as const;
export type LegalDoc = (typeof LEGAL_DOCS)[number];

/** 명시적으로 비공개로 설정한 경우에만 닫는다. */
export function legalPublished(env: Record<string, string | undefined>): boolean {
  return env.LEGAL_PUBLISHED !== "false";
}

export type LegalBlock =
  | { kind: "h1" | "h2" | "p" | "note"; text: string }
  | { kind: "ul" | "ol"; items: string[] }
  | { kind: "table"; head: string[]; rows: string[][] };

const cells = (line: string) => line.slice(1, -1).split("|").map((c) => c.trim());

/** 법무 문서가 쓰는 마크다운 부분집합(제목, 인용, 목록, 표, 문단)만 해석한다. HTML은 만들지 않는다. */
export function parseLegal(source: string): LegalBlock[] {
  const blocks: LegalBlock[] = [];
  const lines = source.split("\n");
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i].trimEnd();
    if (!line) continue;
    if (line.startsWith("## ")) blocks.push({ kind: "h2", text: line.slice(3) });
    else if (line.startsWith("# ")) blocks.push({ kind: "h1", text: line.slice(2) });
    else if (line.startsWith("> ")) blocks.push({ kind: "note", text: line.slice(2) });
    else if (line.startsWith("|")) {
      const head = cells(line);
      const rows: string[][] = [];
      i += 2;
      while (i < lines.length && lines[i].startsWith("|")) rows.push(cells(lines[i++].trimEnd()));
      i--;
      blocks.push({ kind: "table", head, rows });
    } else if (/^(- |\d+\. )/.test(line)) {
      const ordered = !line.startsWith("- ");
      const items: string[] = [];
      while (i < lines.length && /^(- |\d+\. )/.test(lines[i])) items.push(lines[i++].replace(/^(- |\d+\. )/, "").trimEnd());
      i--;
      blocks.push({ kind: ordered ? "ol" : "ul", items });
    } else blocks.push({ kind: "p", text: line });
  }
  return blocks;
}

export async function loadLegal(doc: LegalDoc, locale: string): Promise<LegalBlock[]> {
  const language = isLocale(locale) ? locale : "ko";
  const file = (lang: string) => path.join(process.cwd(), "content", "legal", `${doc}.${lang}.md`);
  try {
    return parseLegal(await readFile(file(language), "utf8"));
  } catch (error) {
    if (language === "ko" || (error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
    return parseLegal(await readFile(file("ko"), "utf8"));
  }
}
