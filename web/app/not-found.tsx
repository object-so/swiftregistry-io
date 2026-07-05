"use client";

import { usePathname } from "next/navigation";
import { defaultLocale, isLocale } from "@/lib/i18n";
import NotFoundContent from "@/components/NotFoundContent";
import "./globals.css";

// 미매칭 URL(예: /en/typo)은 루트 레이아웃이 없어 이 root 404로 폴백된다(=[locale]/not-found가
// 아님). 자체 html/body를 가지며, 요청 로케일을 유지한다(Codex #253 R2). 본문은 NotFoundContent가
// usePathname으로 로케일을 재판별해 렌더하고, 여기서는 <html lang>을 위해 로케일을 구한다.
export default function GlobalNotFound() {
  const seg = usePathname()?.split("/")[1];
  const locale = isLocale(seg) ? seg : defaultLocale;

  return (
    <html lang={locale} data-theme="dark" suppressHydrationWarning>
      <body className="min-h-screen bg-canvas text-ink">
        <NotFoundContent />
      </body>
    </html>
  );
}
