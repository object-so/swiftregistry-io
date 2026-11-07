"use client";

import { useEffect, useId, useRef, useState } from "react";

export function ConsoleMenu({ href, labels }: { href: string; labels: { console: string; userConsole: string; operatorConsole: string; operatorUnavailable: string } }) {
  const [open, setOpen] = useState(false);
  const menuID = useId();
  const root = useRef<HTMLDivElement>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const entry = useRef<HTMLAnchorElement>(null);
  useEffect(() => {
    if (!open) return;
    entry.current?.focus();
    const outside = (event: PointerEvent) => { if (!root.current?.contains(event.target as Node)) setOpen(false); };
    document.addEventListener("pointerdown", outside);
    return () => document.removeEventListener("pointerdown", outside);
  }, [open]);
  return <div ref={root} className="relative" onBlur={event => { if (!event.currentTarget.contains(event.relatedTarget) || event.relatedTarget === trigger.current) setOpen(false); }}>
    <button ref={trigger} type="button" aria-haspopup="menu" aria-expanded={open} aria-controls={open ? menuID : undefined}
      onClick={() => setOpen(!open)} onKeyDown={event => {
        if (["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) { event.preventDefault(); setOpen(true); }
      }} className="sr-control inline-flex min-h-9 items-center gap-2 whitespace-nowrap rounded-lg border border-line px-3 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink">
      {labels.console}<svg aria-hidden="true" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2"><path d="m6 9 6 6 6-6" /></svg>
    </button>
    {open && <div id={menuID} role="menu" aria-label={labels.console} className="sr-menu-enter absolute right-0 top-full z-50 mt-2 w-[min(320px,calc(100vw-32px))] rounded-xl border border-line bg-surface p-1.5 shadow-xl"
      onKeyDown={event => {
        if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); setOpen(false); trigger.current?.focus(); }
        else if (["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) { event.preventDefault(); entry.current?.focus(); }
      }}>
      <a ref={entry} role="menuitem" href={href} onClick={() => setOpen(false)} className="block rounded-lg px-3 py-3 text-sm font-semibold text-ink hover:bg-canvas">{labels.userConsole}</a>
      <button type="button" role="menuitem" disabled aria-disabled="true" className="block w-full rounded-lg px-3 py-3 text-left text-sm text-ink-3">
        <span className="block font-semibold">{labels.operatorConsole}</span>{" "}<span className="mt-1 block text-xs leading-relaxed">{labels.operatorUnavailable}</span>
      </button>
    </div>}
  </div>;
}
