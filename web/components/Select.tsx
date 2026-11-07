"use client";

import { useEffect, useId, useLayoutEffect, useRef, useState, type CSSProperties, type KeyboardEvent } from "react";
import { createPortal } from "react-dom";

export type SelectOption = { value: string; label: string; disabled?: boolean };
type Props = {
  options: SelectOption[];
  label: string;
  locale: string;
  value?: string;
  defaultValue?: string;
  onValueChange?: (value: string) => void;
  name?: string;
  id?: string;
  disabled?: boolean;
  className?: string;
  placeholder?: string;
  "aria-describedby"?: string;
  "aria-invalid"?: boolean | "true" | "false";
};
const copy = {
  ko: { empty: "선택 가능한 항목이 없습니다", placeholder: "선택하세요", close: "닫기" },
  en: { empty: "No options available", placeholder: "Select an option", close: "Close" },
  ja: { empty: "選択できる項目がありません", placeholder: "選択してください", close: "閉じる" },
};

export function Select({ options, label, locale, value, defaultValue, onValueChange, name, id, disabled, className = "", placeholder, ...aria }: Props) {
  const generatedID = useId();
  const triggerID = id ?? generatedID;
  const listID = generatedID + "-list";
  const dialogID = generatedID + "-dialog";
  const text = copy[locale as keyof typeof copy] ?? copy.en;
  const initial = useRef(defaultValue ?? options.find(option => !option.disabled)?.value ?? "");
  const [internal, setInternal] = useState(initial.current);
  const selected = options.find(option => option.value === (value ?? internal)) ?? (value === undefined ? options.find(option => !option.disabled) : undefined);
  const [open, setOpen] = useState(false);
  const [closing, setClosing] = useState(false);
  const exitTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => { if (exitTimer.current) clearTimeout(exitTimer.current); }, []);
  const [sheet, setSheet] = useState(false);
  const [activeValue, setActiveValue] = useState<string | null>(null);
  const [position, setPosition] = useState<CSSProperties | null>(null);
  const trigger = useRef<HTMLButtonElement>(null);
  const popup = useRef<HTMLElement>(null);
  const list = useRef<HTMLDivElement>(null);
  const search = useRef({ text: "", time: 0 });
  const enabled = options.filter(option => !option.disabled);
  const active = enabled.find(option => option.value === activeValue) ?? enabled.find(option => option.value === selected?.value) ?? enabled[0];
  const activeID = active ? listID + "-" + options.indexOf(active) : undefined;

  function close(restore: boolean) {
    // Release the modal focus boundary before returning focus to its trigger.
    if (sheet && (popup.current as HTMLDialogElement | null)?.open) (popup.current as HTMLDialogElement).close();
    if (exitTimer.current) clearTimeout(exitTimer.current);
    // Keep only the inert desktop surface for its visual exit; release semantics now.
    const exit = !sheet && open && typeof window.matchMedia === "function" && !window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    setClosing(exit);
    if (exit) exitTimer.current = setTimeout(() => setClosing(false), 120);
    setOpen(false);
    search.current = { text: "", time: 0 };
    if (restore && !trigger.current?.matches(":disabled")) trigger.current?.focus({ preventScroll: true });
  }
  function choose(option: SelectOption | undefined, restore = true) {
    if (!option || option.disabled || trigger.current?.matches(":disabled")) return;
    if (value === undefined) setInternal(option.value);
    close(restore);
    if (option.value !== selected?.value) onValueChange?.(option.value);
  }
  function place() {
    const rect = trigger.current?.getBoundingClientRect();
    if (!rect) return;
    const above = Math.floor(rect.top - 12);
    const below = Math.floor(innerHeight - rect.bottom - 12);
    setSheet(innerWidth <= 640 || Math.max(above, below) < 120);
    const width = Math.min(Math.max(rect.width, 200), innerWidth - 16);
    const flip = below < 160 && above > below;
    setPosition({ position: "fixed", width, left: Math.max(8, Math.min(rect.left, innerWidth - width - 8)),
      top: flip ? "auto" : rect.bottom + 4, bottom: flip ? innerHeight - rect.top + 4 : "auto",
      right: "auto", maxHeight: Math.max(44, Math.min(320, flip ? above : below)) });
  }
  function show(edge?: "first" | "last") {
    if (exitTimer.current) clearTimeout(exitTimer.current);
    setClosing(false);
    if (trigger.current?.matches(":disabled")) return;
    const option = edge === "first" ? enabled[0] : edge === "last" ? enabled.at(-1)
      : enabled.find(option => option.value === selected?.value) ?? enabled[0];
    setActiveValue(option?.value ?? null);
    place();
    setOpen(true);
  }
  function keyDown(event: KeyboardEvent<HTMLElement>) {
    if (event.nativeEvent.isComposing) return;
    if (sheet && open && event.target !== list.current) return;
    const key = event.key;
    if (key === "Tab") {
      if (open && !sheet) { if (active) choose(active, false); else close(false); }
      return;
    }
    if (key === "Escape") {
      if (open) { event.preventDefault(); event.stopPropagation(); close(true); }
      return;
    }
    if (["ArrowDown", "ArrowUp", "Home", "End", "Enter", " ", "PageDown", "PageUp"].includes(key)) {
      event.preventDefault(); event.stopPropagation();
      if (!open) { show(key === "Home" ? "first" : key === "End" ? "last" : undefined); return; }
      if (key === "Enter" || key === " " || (event.altKey && key === "ArrowUp")) {
        if (active) choose(active); else close(true);
      } else if (key === "Home" || key === "End") setActiveValue((key === "Home" ? enabled[0] : enabled.at(-1))?.value ?? null);
      else if (!(event.altKey && key === "ArrowDown")) {
        const index = enabled.findIndex(option => option.value === active?.value);
        const delta = key === "ArrowDown" ? 1 : key === "ArrowUp" ? -1 : key === "PageDown" ? 10 : -10;
        setActiveValue(enabled[Math.max(0, Math.min(enabled.length - 1, index + delta))]?.value ?? null);
      }
      return;
    }
    if (key.length === 1 && !event.ctrlKey && !event.metaKey && !event.altKey) {
      event.preventDefault(); event.stopPropagation();
      const now = Date.now();
      const query = (now - search.current.time < 700 ? search.current.text : "") + key.toLocaleLowerCase();
      search.current = { text: query, time: now };
      const cycling = [...query].every(character => character === query[0]);
      const needle = cycling ? query[0] : query;
      const start = cycling ? enabled.findIndex(option => option.value === active?.value) + 1 : 0;
      const ordered = [...enabled.slice(start), ...enabled.slice(0, start)];
      const match = ordered.find(option => option.label.toLocaleLowerCase().startsWith(needle));
      if (!open) show();
      if (match) setActiveValue(match.value);
    }
  }

  useEffect(() => {
    if (typeof window.matchMedia !== "function") return;
    const query = window.matchMedia("(max-width: 640px)");
    const update = () => setSheet(query.matches);
    update(); query.addEventListener("change", update);
    return () => query.removeEventListener("change", update);
  }, []);
  useEffect(() => {
    const form = trigger.current?.form;
    const reset = () => { if (value === undefined) setInternal(initial.current); close(false); };
    form?.addEventListener("reset", reset);
    return () => form?.removeEventListener("reset", reset);
  }, [value]);
  useEffect(() => { if (disabled && open) close(false); }, [disabled, open]);
  useLayoutEffect(() => {
    if (!open) return;
    const panel = popup.current;
    const overflow = document.body.style.overflow;
    if (sheet) {
      document.body.style.overflow = "hidden";
      const dialog = panel as HTMLDialogElement;
      if (!dialog.open) dialog.showModal();
      list.current?.focus({ preventScroll: true });
    } else {
      if (panel && "showPopover" in panel) panel.showPopover();
      trigger.current?.focus({ preventScroll: true });
    }
    return () => {
      if (sheet) document.body.style.overflow = overflow;
      if (sheet && (panel as HTMLDialogElement)?.open) (panel as HTMLDialogElement).close();
      else if (panel && "hidePopover" in panel && panel.matches(":popover-open")) panel.hidePopover();
    };
  }, [open, sheet]);
  useLayoutEffect(() => {
    if (open && activeID) document.getElementById(activeID)?.scrollIntoView?.({ block: "nearest" });
  }, [open, activeID, sheet, position]);
  useEffect(() => {
    if (!open) return;
    const outside = (event: PointerEvent) => {
      if (!sheet && !trigger.current?.contains(event.target as Node) && !popup.current?.contains(event.target as Node)) close(false);
    };
    const scroll = (event: Event) => { if (!popup.current?.contains(event.target as Node)) place(); };
    const focus = (event: FocusEvent) => {
      if (!sheet && !trigger.current?.contains(event.target as Node) && !popup.current?.contains(event.target as Node)) close(false);
    };
    const observer = new MutationObserver(() => { if (trigger.current?.matches(":disabled")) close(false); });
    for (let node: HTMLElement | null = trigger.current; node; node = node.parentElement) {
      if (node === trigger.current || node.tagName === "FIELDSET") observer.observe(node, { attributes: true, attributeFilter: ["disabled"] });
    }
    document.addEventListener("pointerdown", outside);
    document.addEventListener("focusin", focus);
    document.addEventListener("scroll", scroll, true);
    window.addEventListener("resize", place);
    return () => { observer.disconnect(); document.removeEventListener("pointerdown", outside); document.removeEventListener("focusin", focus); document.removeEventListener("scroll", scroll, true); window.removeEventListener("resize", place); };
  }, [open, sheet]);

  const choices = open || closing ? <div ref={list} id={listID} role="listbox" aria-label={label} tabIndex={sheet ? 0 : -1}
    aria-activedescendant={sheet ? activeID : undefined} className="sr-select-list">
    {options.length === 0 && <p role="status" className="p-3 text-sm text-ink-2">{text.empty}</p>}
    {options.map((option, index) => <div key={option.value} id={listID + "-" + index} role="option"
      aria-selected={option.value === selected?.value} aria-disabled={option.disabled || undefined}
      data-active={option.value === active?.value} className="sr-select-option"
      onMouseDown={event => { if (!sheet) event.preventDefault(); }}
      onMouseMove={() => { if (!option.disabled) setActiveValue(option.value); }} onClick={() => choose(option)}>
      <span className="min-w-0 flex-1 [overflow-wrap:anywhere]">{option.label}</span>
      {option.value === selected?.value && <svg aria-hidden="true" width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" className="shrink-0"><path d="m5 12 4 4L19 6" /></svg>}
    </div>)}
  </div> : null;
  const portalHost = open || closing ? trigger.current?.closest("dialog") ?? document.body : null;
  return <>
    <button ref={trigger} id={triggerID} type="button" role="combobox" aria-label={label} aria-expanded={open && !disabled}
      aria-haspopup={sheet ? "dialog" : "listbox"} aria-controls={open ? sheet ? dialogID : listID : undefined}
      aria-activedescendant={open && !sheet ? activeID : undefined} disabled={disabled} {...aria}
      title={selected?.label} className={`sr-select ${className}`} onKeyDown={keyDown} onClick={() => open ? close(true) : show()}>
      <span className="flex min-w-0 items-center gap-2"><span className="min-w-0 flex-1 truncate">{selected?.label ?? placeholder ?? (options.length ? text.placeholder : text.empty)}</span>
        <svg aria-hidden="true" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" className="shrink-0"><path d="m6 9 6 6 6-6" /></svg></span>
    </button>
    {name && <input type="hidden" name={name} value={selected?.value ?? ""} disabled={disabled || !selected || selected.disabled} />}
    {(open || closing) && !disabled && portalHost && createPortal(sheet
      ? <dialog ref={node => { popup.current = node; }} id={dialogID} aria-label={label} className="sr-select-sheet" onKeyDown={keyDown}
          onCancel={event => { event.preventDefault(); event.stopPropagation(); close(true); }}
          onClick={event => { const r = event.currentTarget.getBoundingClientRect(); if (event.target === event.currentTarget && (event.clientX < r.left || event.clientX > r.right || event.clientY < r.top || event.clientY > r.bottom)) close(true); }}>
          <div className="mb-3 flex items-center justify-between gap-3"><span className="font-semibold">{label}</span><button type="button" className="min-h-9 rounded-md px-3 text-sm text-ink-2" onClick={() => close(true)}>{text.close}</button></div>{choices}
        </dialog>
      : <div ref={node => { popup.current = node; }} {...(typeof HTMLElement !== "undefined" && "showPopover" in HTMLElement.prototype ? { popover: "manual" as const } : {})}
          aria-hidden={closing || undefined} inert={closing || undefined} data-closing={closing || undefined}
          className="sr-select-popup" style={position ?? { visibility: "hidden" }}>{choices}</div>, portalHost)}
  </>;
}
