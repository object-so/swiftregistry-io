"use client";

import { notFound, useServerInsertedHTML } from "next/navigation";
import { getDictionary, type Locale } from "@/lib/i18n";
import { publicHref } from "@/lib/urls";

// Next 16 streams an empty error shell when the document throws before its
// first flush. Register the no-script content *before* triggering that 404.
// The interactive visit still renders the normal not-found.tsx boundary.
export function PublicDocumentMiss({ locale }: { locale: Locale }): never {
  let emitted = false;
  useServerInsertedHTML(() => {
    if (emitted) return null;
    emitted = true;
    const t = getDictionary(locale).error;
    return <noscript>
      <main lang={locale} style={{ maxWidth: "34rem", margin: "12vh auto", padding: "1.5rem", fontFamily: "system-ui, sans-serif" }}>
        <strong>{t.code}</strong>
        <h1>{t.title}</h1>
        <p>{t.body}</p>
        <nav>
          <a href={publicHref(`/${locale}`)}>{t.home}</a>
          {" · "}
          <a href={publicHref(`/${locale}/status`)}>{t.status}</a>
        </nav>
      </main>
    </noscript>;
  });
  notFound();
}
