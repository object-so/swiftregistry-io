"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { getDictionary, defaultLocale, isLocale } from "@/lib/i18n";

// Next.js not-found 경계는 params(locale)를 받지 못하므로, 현재 경로의 첫 세그먼트로 로케일을
// 판별해 요청 로케일 그대로 404를 렌더한다(주변 헤더/푸터 셸의 로케일과 일치 — Codex #253).
export default function NotFound() {
  const pathname = usePathname();
  const seg = pathname?.split("/")[1];
  const locale = isLocale(seg) ? seg : defaultLocale;
  const t = getDictionary(locale).error;

  return (
    <main className="mx-auto grid min-h-[70vh] max-w-lg place-items-center px-6 py-12">
      <div className="text-center">
        {/* 큰 코드 — 의미 전달 텍스트라 light 대비 위해 text-accent-ink. */}
        <div className="font-mono text-6xl font-extrabold leading-none tracking-tighter text-accent-ink">
          {t.code}
        </div>
        <h1 className="mt-4 text-2xl font-extrabold tracking-tight text-ink">
          {t.title}
        </h1>
        <p className="mt-3 text-md leading-relaxed text-ink-2">{t.body}</p>
        <div className="mt-6 flex flex-wrap justify-center gap-2.5">
          <Link
            href={`/${locale}`}
            className="rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {t.home}
          </Link>
          <Link
            href={`/${locale}/status`}
            className="rounded-lg border border-line px-5 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
          >
            {t.status}
          </Link>
        </div>
      </div>
    </main>
  );
}
