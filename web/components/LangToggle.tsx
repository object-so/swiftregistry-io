"use client";

import { usePathname, useRouter } from "next/navigation";
import { locales } from "@/lib/i18n";

const NATIVE_LABEL: Record<string, string> = {
  ko: "한국어",
  en: "English",
  ja: "日本語",
};

/// 언어 전환 — 현재 경로의 첫 `/locale` 세그먼트를 선택한 locale로 교체해 이동한다.
/// 네이티브 `<select>`로 접근성·키보드 조작을 공짜로 얻는다.
export function LangToggle({ locale, label }: { locale: string; label: string }) {
  const pathname = usePathname();
  const router = useRouter();

  function onChange(event: React.ChangeEvent<HTMLSelectElement>) {
    const next = event.target.value;
    const rest = pathname.replace(/^\/[^/]+/, "");
    // 언어만 바꾸고 같은 페이지에 머무르므로 query/hash(예: ?plan=…, utm_*, #anchor)를 보존한다.
    // onChange는 클릭 시 클라이언트에서만 실행되므로 useSearchParams 훅(정적 생성 영향) 없이
    // window.location에서 직접 읽는다.
    const search = typeof window !== "undefined" ? window.location.search : "";
    const hash = typeof window !== "undefined" ? window.location.hash : "";
    router.push(`/${next}${rest}${search}${hash}`);
  }

  return (
    <label className="relative inline-flex items-center">
      <span className="sr-only">{label}</span>
      <GlobeIcon />
      <select
        value={locale}
        onChange={onChange}
        aria-label={label}
        className="cursor-pointer appearance-none rounded-lg border border-line bg-transparent py-2 pl-8 pr-7 text-sm text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
      >
        {locales.map((code) => (
          <option key={code} value={code} className="bg-surface text-ink">
            {NATIVE_LABEL[code] ?? code.toUpperCase()}
          </option>
        ))}
      </select>
      <ChevronIcon />
    </label>
  );
}

function GlobeIcon() {
  return (
    <svg
      width="15"
      height="15"
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
      className="pointer-events-none absolute left-2.5 text-ink-3"
    >
      <circle cx="12" cy="12" r="9" stroke="currentColor" strokeWidth="1.6" />
      <path
        d="M3 12h18M12 3c2.5 2.5 2.5 15 0 18M12 3c-2.5 2.5-2.5 15 0 18"
        stroke="currentColor"
        strokeWidth="1.6"
      />
    </svg>
  );
}

function ChevronIcon() {
  return (
    <svg
      width="12"
      height="12"
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
      className="pointer-events-none absolute right-2.5 text-ink-3"
    >
      <path
        d="m6 9 6 6 6-6"
        stroke="currentColor"
        strokeWidth="2"
        strokeLinecap="round"
        strokeLinejoin="round"
      />
    </svg>
  );
}
