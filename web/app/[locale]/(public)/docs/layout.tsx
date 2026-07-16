import type { ReactNode } from "react";
import { getDictionary } from "@/lib/i18n";
import DocsNav from "@/components/DocsNav";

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
  const items = [
    { href: `/${locale}/docs/basics`, label: t.basics.title },
    { href: `/${locale}/docs/quickstart`, label: t.quickstart.title },
    { href: `/${locale}/docs/migration`, label: t.migration.title },
    { href: `/${locale}/docs/xcode`, label: t.xcode.title },
    { href: `/${locale}/docs/ci`, label: t.ci.title },
    { href: `/${locale}/docs/troubleshooting`, label: t.troubleshooting.title },
    { href: `/${locale}/docs/api`, label: t.api.title },
    { href: `/${locale}/docs/setup`, label: t.setup.title },
  ];

  return (
    <div className="mx-auto flex max-w-5xl gap-4">
      <aside className="hidden w-52 shrink-0 pl-6 pt-20 sm:block">
        <div className="sticky top-20">
          <DocsNav items={items} label={t.docsLabel} />
        </div>
      </aside>
      <div className="min-w-0 flex-1">{children}</div>
    </div>
  );
}
