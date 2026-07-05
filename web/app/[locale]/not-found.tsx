import Link from "next/link";
import { getDictionary, defaultLocale } from "@/lib/i18n";

// Next.js not-found 경계는 params(locale)를 받지 못하므로 기본 로케일 사전으로 렌더한다.
// Claude Design error 화면 재현: 중앙 정렬 + 큰 mono 코드 + 제목·본문 + 홈·상태 링크.
export default function NotFound() {
  const t = getDictionary(defaultLocale).error;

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
            href={`/${defaultLocale}`}
            className="rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
          >
            {t.home}
          </Link>
          <Link
            href={`/${defaultLocale}/status`}
            className="rounded-lg border border-line px-5 py-2.5 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
          >
            {t.status}
          </Link>
        </div>
      </div>
    </main>
  );
}
