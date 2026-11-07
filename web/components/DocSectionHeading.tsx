import type { ReactNode } from "react";

export function DocSectionHeading({ id, step, className, children }: {
  id: string; step?: number; className?: string; children: ReactNode;
}) {
  return <h2 id={id} tabIndex={-1} className={`scroll-mt-24 text-ink ${className ?? "text-md font-bold tracking-snug"}`}>
    <a href={`#${id}`} className="group inline-flex max-w-full items-start gap-3 hover:underline">
      {step !== undefined && <span aria-hidden="true" className="grid size-7 shrink-0 place-items-center rounded-full border border-line text-sm font-semibold text-accent-ink">{step}</span>}
      <span className="min-w-0">{children}</span>
      <span aria-hidden="true" className="font-mono text-accent-ink opacity-0 group-hover:opacity-100 group-focus-visible:opacity-100">#</span>
    </a>
  </h2>;
}
