"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { getDictionary } from "@/lib/i18n";
import type { Locale } from "@/lib/i18n";
import type { ReleaseDocumentResult } from "@/lib/api/release-document";
import { getPublicRelease, type PublicReleaseResult } from "@/lib/api/public-release";
import { Badge } from "./Badge";
import { CodeBlock } from "./CodeBlock";
import NotFoundContent from "./NotFoundContent";

export type PublicReleaseDetailProps = { locale: Locale; scope: string; name: string; version: string; initial?: PublicReleaseResult; initialOutcome?: ReleaseDocumentResult };
type ReadState = { kind: "loading" } | PublicReleaseResult | ReleaseDocumentResult;
const focus = "focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-accent";

export function PublicReleaseDetail(props: PublicReleaseDetailProps) {
  return <ReleasePanel key={JSON.stringify([props.locale, props.scope, props.name, props.version])} {...props} />;
}
function ReleasePanel({ locale, scope, name, version, initial, initialOutcome }: PublicReleaseDetailProps) {
  const t = getDictionary(locale), copy = t.releaseDetail;
  const [state, setState] = useState<ReadState>(initial ?? (initialOutcome && initialOutcome.kind !== "present" ? initialOutcome : { kind: "loading" }));
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (initial && attempt === 0) { setState(initial); return; }
    if (initialOutcome && initialOutcome.kind !== "present" && attempt === 0) { setState(initialOutcome); return; }
    const controller = new AbortController(); let active = true;
    setState({ kind: "loading" });
    const load = async () => {
      try {
        const result = await getPublicRelease(scope, name, version, locale, controller.signal, attempt === 0 && initialOutcome?.kind === "present" ? initialOutcome.metadata : undefined);
        if (active && result.kind !== "aborted") setState(result);
      } catch { if (active) setState({ kind: "unavailable" }); }
    };
    void load();
    return () => { active = false; controller.abort(); };
  }, [scope, name, version, locale, attempt, initial, initialOutcome]);

  if (state.kind === "notFound") return <NotFoundContent />;
  const release = state.kind === "found" ? state.release : undefined;
  const id = release?.id ?? `${scope}.${name}`;
  const [packageScope, packageName] = release ? release.id.split(".") : [scope, name];
  const packageHref = `/${locale}/packages/${encodeURIComponent(packageScope)}/${encodeURIComponent(packageName)}`;
  const loading = state.kind === "loading" || state.kind === "present" || state.kind === "aborted";
  return <main className="mx-auto max-w-[920px] px-6 pb-20 pt-10" aria-busy={loading}>
    <Link href={packageHref} className={`break-all text-[13px] text-ink-3 hover:text-ink-2 ${focus}`}>← {id}</Link>
    <div className="mt-3.5 flex flex-wrap items-center gap-3.5">
      <h1 className="min-w-0 break-all font-mono text-[26px] font-bold tracking-[-0.02em] text-ink">{id} <span className="text-accent">{release?.version ?? version}</span></h1>
      {release && <Badge status="success">{copy.available}</Badge>}
      {state.kind === "gone" && <Badge status="warning">{copy.withdrawn}</Badge>}
    </div>
    {loading ? <p role="status" className="mt-4 text-sm text-ink-2">{t.signingUI.loading}</p>
      : state.kind === "gone" ? <div className="mt-6 text-sm text-ink-2"><p>{copy.withdrawnBody}</p><Link href={`${packageHref}#releases`} className={`mt-4 inline-block text-accent-ink underline ${focus}`}>{t.package.releases}</Link></div>
      : !release ? <div role="alert" className="mt-6 rounded-xl border border-line bg-surface p-5">
        <p className="text-sm text-ink-2">{state.kind === "rateLimited" ? copy.rateLimited : t.appError.body}</p>
        <button type="button" onClick={() => { setState({ kind: "loading" }); setAttempt(n => n + 1); }}
          className={`mt-4 rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink hover:border-line-strong ${focus}`}>{t.appError.retry}</button>
      </div> : <>
        {release.publishedAt && <p className="mt-2 text-[13.5px] text-ink-3">{t.package.published} <time dateTime={release.publishedAt}>{new Date(release.publishedAt).toLocaleString(locale, { timeZone: "UTC" })} UTC</time></p>}
        <dl className="mt-6 rounded-xl border border-line bg-elevated px-[18px] py-4">
          <dt className="text-xs font-semibold text-ink-3">SHA-256</dt>
          <dd className="mt-1.5 break-all font-mono text-[13.5px] text-ink">{release.checksum ?? t.signingUI.unavailable}</dd>
        </dl>
        <h2 className="mt-7 text-base font-bold text-ink">{copy.manifest}</h2>
        {release.manifest !== null ? <CodeBlock code={release.manifest} language="Package.swift" className="mt-3 rounded-xl"
          copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} regionLabel={t.codeBlock.region} />
          : <p className="mt-3 text-sm text-ink-3">{t.signingUI.unavailable}</p>}
        <h2 className="mt-6 text-base font-bold text-ink">{copy.artifact}</h2>
        {release.archiveURL !== null ? <CodeBlock code={release.archiveURL} language="URL" className="mt-3 rounded-xl"
          copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} regionLabel={t.codeBlock.region} />
          : <p className="mt-3 text-sm text-ink-3">{t.signingUI.unavailable}</p>}
      </>}
  </main>;
}
