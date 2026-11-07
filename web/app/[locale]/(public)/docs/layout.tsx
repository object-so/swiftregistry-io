import type { ReactNode } from "react";
import { getDictionary } from "@/lib/i18n";
import DocsNav from "@/components/DocsNav";
import { DOC_TOPICS } from "@/lib/docs";

// 문서 공통 레이아웃 — 좌측 사이드바 nav + 본문. 라벨은 서버에서 계산해 client DocsNav에 넘긴다
// (사전 JSON을 클라이언트 번들에 넣지 않기 위함). 각 문서 페이지는 자체 컨테이너를 유지한다.
export default async function DocsLayout({
  children,
  params,
}: {
  children: ReactNode;
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const items = DOC_TOPICS.map(key => ({ href: `/${locale}/docs/${key}`, label: t[key].title }));

  return (
    <div className="mx-auto flex w-full max-w-[1180px] flex-col gap-5 px-4 py-8 pb-16 sm:flex-row sm:gap-10 sm:px-6 sm:py-10 sm:pb-20">
      <DocsNav items={items} label={t.docsLabel} rootHref={`/${locale}/docs`} contentsLabel={t.docsHome.contents} indexLabel={t.docsHome.allDocs} />
      <div className="min-w-0 flex-1">{children}</div>
    </div>
  );
}
