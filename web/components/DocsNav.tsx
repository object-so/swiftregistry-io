"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";

type Item = { href: string; label: string };

// 문서 사이드바 — 라벨은 서버 layout이 계산해 props로 넘긴다(client 번들에 사전 JSON 미포함).
// 여기서는 usePathname으로 활성 항목만 판별한다(Codex #257).
export default function DocsNav({
  items,
  label,
}: {
  items: Item[];
  label: string;
}) {
  const pathname = usePathname() ?? "";

  return (
    <nav aria-label={label}>
      <p className="mb-3 text-2xs font-semibold uppercase tracking-wider text-ink-3">
        {label}
      </p>
      <ul className="flex flex-col gap-1">
        {items.map((item) => {
          const active = pathname === item.href;
          return (
            <li key={item.href}>
              <Link
                href={item.href}
                aria-current={active ? "page" : undefined}
                className={`block rounded-md px-3 py-1.5 text-sm leading-snug transition-colors ${
                  active
                    ? "bg-surface font-semibold text-ink"
                    : "text-ink-2 hover:text-ink"
                }`}
              >
                {item.label}
              </Link>
            </li>
          );
        })}
      </ul>
    </nav>
  );
}
