"use client";

import { useEffect } from "react";
import Link from "next/link";
import { usePathname } from "next/navigation";
import { getDictionary, defaultLocale, isLocale } from "@/lib/i18n";

// [locale] 세그먼트의 페이지 렌더 중 런타임 에러를 잡는 바운더리(Next App Router 특수 파일).
// 특수 파일이라 서버 props를 못 받고 client여야 하므로, 404(NotFoundContent)와 동일하게
// usePathname으로 로케일을 판별한다. 보안: 에러 내부(message/stack)는 화면에 노출하지 않고
// 콘솔 로깅만 한다(원문은 관측용, 사용자에겐 일반 카피).
export default function ErrorBoundary({
  error,
  reset,
}: {
  error: Error & { digest?: string };
  reset: () => void;
}) {
  useEffect(() => {
    console.error(error);
  }, [error]);

  const seg = usePathname()?.split("/")[1];
  const locale = isLocale(seg) ? seg : defaultLocale;
  const t = getDictionary(locale).appError;

  return (
    <main className="mx-auto grid min-h-[70vh] max-w-lg place-items-center px-6 py-12">
      <div className="text-center" role="alert">
        {/* 경고 아이콘 — 의미 전달 색이라 light 대비 위해 text-accent-ink. 장식이므로 aria-hidden. */}
        <svg
          width="52"
          height="52"
          viewBox="0 0 24 24"
          fill="none"
          stroke="currentColor"
          strokeWidth="1.75"
          strokeLinecap="round"
          strokeLinejoin="round"
          aria-hidden="true"
          className="mx-auto text-accent-ink"
        >
          <path d="M10.3 3.9 1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z" />
          <path d="M12 9v4M12 17h.01" />
        </svg>
        <h1 className="mt-4 text-2xl font-extrabold tracking-tight text-ink">
          {t.title}
        </h1>
        <p className="mt-3 text-md leading-relaxed text-ink-2">{t.body}</p>
        <div className="mt-6 flex flex-wrap justify-center gap-2.5">
          <button
            type="button"
            onClick={reset}
            className="rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {t.retry}
          </button>
          <Link
            href={`/${locale}`}
            className="rounded-lg border border-line px-5 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
          >
            {t.home}
          </Link>
        </div>
      </div>
    </main>
  );
}
