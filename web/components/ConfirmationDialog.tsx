"use client";

import { useEffect, useRef, type ReactNode } from "react";

export function ConfirmationDialog({ label, onCancel, children }: { label: string; onCancel: () => void; children: ReactNode }) {
  const dialog = useRef<HTMLDialogElement>(null);
  useEffect(() => {
    const element = dialog.current;
    element?.showModal();
    return () => element?.close();
  }, []);
  return <dialog ref={dialog} aria-label={label} onCancel={event => { event.preventDefault(); onCancel(); }} className="fixed inset-0 m-auto max-h-[90vh] w-[min(28rem,90vw)] overflow-auto rounded-2xl border border-line bg-surface p-6 text-ink shadow-xl backdrop:bg-black/60">{children}</dialog>;
}
