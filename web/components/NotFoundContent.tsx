"use client";

import Link from "next/link";
import { usePathname } from "next/navigation";
import { getDictionary, defaultLocale, isLocale } from "@/lib/i18n";
import { publicHref } from "@/lib/urls";

// 요청 경로의 첫 세그먼트로 로케일을 판별해 404 본문을 렌더한다.
// [locale]/not-found(셸 안)와 root app/not-found(자체 html/body)가 공유 — 둘 다 요청 로케일 유지.
export default function NotFoundContent({ as: Root = "main" }: { as?: "main" | "div" }) {
  const seg = usePathname()?.split("/")[1];
  const locale = isLocale(seg) ? seg : defaultLocale;
  const t = getDictionary(locale).error;

  return (
    <Root className="mx-auto grid min-h-[70vh] max-w-lg place-items-center px-6 py-12">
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
            href={publicHref(`/${locale}`)}
            className="rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {t.home}
          </Link>
          <Link
            href={publicHref(`/${locale}/status`)}
            className="rounded-lg border border-line px-5 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
          >
            {t.status}
          </Link>
        </div>
      </div>
    </Root>
  );
}
