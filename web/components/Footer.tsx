import type { Dictionary } from "@/lib/i18n";
import { Logo } from "./Logo";

/// 글로벌 푸터 — 워드마크 + 카피라이트/태그라인.
export function Footer({ dict }: { dict: Dictionary }) {
  return (
    <footer className="border-t border-line">
      <div className="mx-auto flex max-w-6xl flex-col gap-4 px-6 py-10 text-sm text-ink-3 sm:flex-row sm:items-center sm:justify-between">
        <div className="flex flex-col gap-2">
          <Logo />
          <p>{dict.footer.tagline}</p>
        </div>
        <p>{dict.footer.copyright}</p>
      </div>
    </footer>
  );
}
