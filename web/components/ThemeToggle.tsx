"use client";

import { useEffect, useState } from "react";

type Theme = "dark" | "light";

/// 다크/라이트 토글. `data-theme`(html)를 바꾸고 localStorage에 저장한다.
/// 저장/시스템 선택을 복원하며, storage 접근 실패 시 layout의 html 속성을 유지한다.
export function ThemeToggle({ label }: { label: string }) {
  const [theme, setTheme] = useState<Theme>("dark");

  useEffect(() => {
    let current = document.documentElement.getAttribute("data-theme");
    // Error documents can retain the server attribute instead of the pre-paint selection.
    try {
      const stored = localStorage.getItem("theme");
      if (stored === "light" || stored === "dark") current = stored;
      else if (typeof window.matchMedia === "function") current = window.matchMedia("(prefers-color-scheme: light)").matches ? "light" : "dark";
    } catch { /* Keep the document selection when storage is unavailable. */ }
    const selected = current === "light" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", selected);
    setTheme(selected);
    const observer = new MutationObserver(() => setTheme(document.documentElement.getAttribute("data-theme") === "light" ? "light" : "dark"));
    observer.observe(document.documentElement, { attributes: true, attributeFilter: ["data-theme"] });
    return () => observer.disconnect();
  }, []);

  function toggle() {
    const next: Theme = theme === "dark" ? "light" : "dark";
    document.documentElement.setAttribute("data-theme", next);
    try {
      localStorage.setItem("theme", next);
    } catch {
      // localStorage 비활성(프라이빗 모드 등) — 토글은 세션 내에서만 유지.
    }
    setTheme(next);
  }

  return (
    <button
      type="button"
      onClick={toggle}
      aria-label={label}
      title={label}
      aria-pressed={theme === "light"}
      className="sr-control grid size-9 place-items-center rounded-lg border border-line text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
    >
      {theme === "dark" ? <MoonIcon /> : <SunIcon />}
    </button>
  );
}

function MoonIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" aria-hidden="true">
      <path
        d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8Z"
        stroke="currentColor"
        strokeWidth="1.8"
        strokeLinejoin="round"
      />
    </svg>
  );
}

function SunIcon() {
  return (
    <svg width="16" height="16" viewBox="0 0 24 24" fill="none" aria-hidden="true">
      <circle cx="12" cy="12" r="4" stroke="currentColor" strokeWidth="1.8" />
      <path
        d="M12 2v2M12 20v2M2 12h2M20 12h2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M19.1 4.9l-1.4 1.4M6.3 17.7l-1.4 1.4"
        stroke="currentColor"
        strokeWidth="1.8"
        strokeLinecap="round"
      />
    </svg>
  );
}
