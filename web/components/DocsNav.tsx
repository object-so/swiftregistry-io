"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { getDictionary, defaultLocale, isLocale } from "@/lib/i18n";

// 문서 사이드바 — 현재 경로의 로케일·활성 문서를 usePathname으로 판별한다.
export default function DocsNav() {
  const pathname = usePathname() ?? "";
  const seg = pathname.split("/")[1];
  const locale = isLocale(seg) ? seg : defaultLocale;
  const t = getDictionary(locale);

  const items = [
    { href: `/${locale}/docs/basics`, label: t.basics.title },
    { href: `/${locale}/docs/quickstart`, label: t.quickstart.title },
    { href: `/${locale}/docs/migration`, label: t.migration.title },
    { href: `/${locale}/docs/xcode`, label: t.xcode.title },
  ];

  return (
    <nav aria-label={t.docsLabel}>
      <p className="mb-3 text-2xs font-semibold uppercase tracking-wider text-ink-3">
        {t.docsLabel}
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
