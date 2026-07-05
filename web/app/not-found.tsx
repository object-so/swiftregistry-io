import Link from "next/link";
import { getDictionary, defaultLocale } from "@/lib/i18n";
import "./globals.css";

// 루트(로케일 세그먼트 밖) 미매칭 요청의 최후 방어 404. 미들웨어가 대부분의 경로를 로케일
// 접두로 리다이렉트하므로 실제로는 드물지만, 루트 레이아웃이 없어 자체 html/body를 갖는다(Codex #253).
export default function GlobalNotFound() {
  const t = getDictionary(defaultLocale).error;

  return (
    <html lang={defaultLocale} data-theme="dark" suppressHydrationWarning>
      <body className="min-h-screen bg-canvas text-ink">
        <main className="mx-auto grid min-h-screen max-w-lg place-items-center px-6 py-12">
          <div className="text-center">
            <div className="font-mono text-6xl font-extrabold leading-none tracking-tighter text-accent-ink">
              {t.code}
            </div>
            <h1 className="mt-4 text-2xl font-extrabold tracking-tight">
              {t.title}
            </h1>
            <p className="mt-3 text-md text-ink-2">{t.body}</p>
            <Link
              href={`/${defaultLocale}`}
              className="mt-6 inline-flex rounded-lg bg-accent px-5 py-2.5 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
            >
              {t.home}
            </Link>
          </div>
        </main>
      </body>
    </html>
  );
}
