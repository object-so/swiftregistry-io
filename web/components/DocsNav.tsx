"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { useLayoutEffect, useRef } from "react";

type Item = { href: string; label: string };

// 문서 사이드바 — 라벨은 서버 layout이 계산해 props로 넘긴다(client 번들에 사전 JSON 미포함).
// 여기서는 usePathname으로 활성 항목만 판별한다(Codex #257).
export default function DocsNav({
  items,
  label,
  rootHref,
  contentsLabel,
  indexLabel,
}: {
  items: Item[];
  label: string;
  rootHref: string;
  contentsLabel: string;
  indexLabel: string;
}) {
  const pathname = usePathname() ?? "";
  const details = useRef<HTMLDetailsElement>(null);
  const previousPath = useRef(pathname);
  useLayoutEffect(() => {
    if (previousPath.current !== pathname && details.current) details.current.open = false;
    previousPath.current = pathname;
  }, [pathname]);
  if (pathname === rootHref) return null;
  const current = items.find(item => item.href === pathname);

  function links() {
    return <ul className="flex flex-col gap-0.5">
        {items.map((item) => {
          const active = pathname === item.href;
          return (
            <li key={item.href}>
              <Link
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={`flex min-h-11 items-center rounded-lg border-l-2 px-3 py-2 text-[13.5px] leading-snug transition-colors sm:min-h-9 ${
                  active
                    ? "border-accent-ink bg-surface font-semibold text-ink"
                    : "border-transparent text-ink-2 hover:bg-surface hover:text-ink"
                }`}
              >
                {item.label}
              </Link>
            </li>
          );
        })}
      </ul>;
  }
  return <>
    <aside className="hidden w-[220px] shrink-0 sm:block">
      <div className="sticky top-[84px]">
        <Link href={rootHref} className="mb-3 inline-flex min-h-9 items-center text-xs font-bold uppercase tracking-wide text-ink-3 hover:text-ink">{label}</Link>
        <nav aria-label={label}>{links()}</nav>
      </div>
    </aside>
    <details ref={details} className="group rounded-xl border border-line bg-surface sm:hidden">
      <summary className="flex min-h-11 cursor-pointer list-none items-center justify-between gap-3 rounded-xl px-3 py-2 text-sm font-semibold text-ink [&::-webkit-details-marker]:hidden">
        <span className="min-w-0 truncate">{contentsLabel}{current ? `: ${current.label}` : ""}</span>
        <svg aria-hidden="true" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" className="shrink-0 group-open:rotate-180"><path d="m6 9 6 6 6-6" /></svg>
      </summary>
      <div className="border-t border-line p-2">
        <Link href={rootHref} className="flex min-h-11 items-center px-3 text-sm font-semibold text-accent-ink hover:underline">{indexLabel}</Link>
        <nav aria-label={label}>{links()}</nav>
      </div>
    </details>
  </>;
}
