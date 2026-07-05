import type { ReactNode } from "react";
import DocsNav from "@/components/DocsNav";

// 문서 공통 레이아웃 — 좌측 사이드바 nav + 본문. 각 문서 페이지는 자체 컨테이너를 유지한다.
export default function DocsLayout({ children }: { children: ReactNode }) {
  return (
    <div className="mx-auto flex max-w-5xl gap-4">
      <aside className="hidden w-52 shrink-0 pl-6 pt-20 sm:block">
        <div className="sticky top-20">
          <DocsNav />
        </div>
      </aside>
      <div className="min-w-0 flex-1">{children}</div>
    </div>
  );
}
