"use client";
import { Select } from "./Select";
import Link from "next/link";
import { useEffect, useId, useState } from "react";
import { getDictionary, type Locale } from "@/lib/i18n";
import { getPublicReleaseList, type PublicReleaseListResult } from "@/lib/api/public-release";
import NotFoundContent from "./NotFoundContent";
import { CodeBlock } from "./CodeBlock";
import type { ReleaseDocumentResult } from "@/lib/api/release-document";
import { Badge } from "./Badge";

type Props = { locale: Locale; scope: string; name: string; initialOutcome?: ReleaseDocumentResult };
export function PublicPackageReleases(props: Props) {
  return <PackageReleases key={JSON.stringify([props.locale, props.scope, props.name])} {...props} />;
}
function PackageReleases({ locale, scope, name, initialOutcome }: Props) {
  const t = getDictionary(locale);
  const initialList = initialOutcome?.kind === "present" ? initialOutcome.list : undefined;
  const [state, setState] = useState<PublicReleaseListResult | ReleaseDocumentResult | { kind: "loading" }>(initialList ?? (initialOutcome && initialOutcome.kind !== "present" ? initialOutcome : { kind: "loading" }));
  const selectID = useId();
  const [selectedVersion, setSelectedVersion] = useState("");
  const [attempt, setAttempt] = useState(0);
  useEffect(() => {
    if (initialList && attempt === 0) { setState(initialList); return; }
    if (initialOutcome && initialOutcome.kind !== "present" && attempt === 0) { setState(initialOutcome); return; }
    const controller = new AbortController(); let active = true;
    setState({ kind: "loading" });
    void getPublicReleaseList(scope, name, locale, controller.signal).then(result => {
      if (active && result.kind !== "aborted") setState(result);
    }).catch(() => { if (active) setState({ kind: "unavailable" }); });
    return () => { active = false; controller.abort(); };
  }, [scope, name, locale, attempt, initialOutcome, initialList]);
  if (state.kind === "notFound") return <NotFoundContent />;
  const found = state.kind === "found" ? state : undefined;
  const loading = state.kind === "loading" || state.kind === "aborted" || state.kind === "present";
  const focus = "focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-accent";
  return <main className="mx-auto max-w-[920px] px-6 pb-20 pt-10" aria-busy={loading}>
    <Link href={`/${locale}/packages`} className={`text-sm text-ink-3 hover:text-ink ${focus}`}>← {t.package.back}</Link>
    <h1 className="mt-4 break-all font-mono text-[26px] font-bold text-ink">{found?.id ?? `${scope}.${name}`}</h1>
    {found && <section className="mt-6">
      <h2 className="text-base font-bold text-ink">{t.package.install}</h2>
      <p className="mt-2 text-sm text-ink-2">{t.package.installDesc}</p>
      <p className="mt-4 text-xs font-semibold text-ink-2">1. {t.package.register}</p>
      <CodeBlock code="swift package-registry set https://registry.swiftregistry.io" language="bash" className="mt-2"
        copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} regionLabel={t.codeBlock.region} />
      <label htmlFor={selectID} className="mt-4 block text-xs font-semibold text-ink-2">2. {t.package.addDependency}</label>
      <Select locale={locale} label={`2. ${t.package.addDependency}`} id={selectID} value={selectedVersion} onValueChange={setSelectedVersion}
        options={[{ value: "", label: t.package.releases }, ...found.releases.filter(release => !release.withdrawn).map(release => ({ value: release.version, label: release.version }))]}
        className={`mt-2 max-w-full rounded-lg border border-line bg-surface p-2 text-sm text-ink ${focus}`} />
      {found.releases.some(release => release.version === selectedVersion && !release.withdrawn) && <CodeBlock
        code={`.package(id: "${found.id}", from: "${selectedVersion}")`} language="swift" className="mt-2"
        copyLabel={t.codeBlock.copy} copiedLabel={t.codeBlock.copied} failedLabel={t.codeBlock.failed} regionLabel={t.codeBlock.region} />}
    </section>}
    <section id="releases" className="mt-6">
      <h2 className="text-base font-bold text-ink">{t.package.releases}</h2>
      {loading ? <p role="status" className="mt-4 text-sm text-ink-2">{t.signingUI.loading}</p>
        : found ? <ul className="mt-3 divide-y divide-line rounded-xl border border-line bg-surface">
          {found.releases.map(release => <li key={release.version} className="flex flex-wrap items-center justify-between gap-3 px-5 py-3.5">
            <Link href={`/${locale}/packages/${found.id.split(".").map(encodeURIComponent).join("/")}/${encodeURIComponent(release.version)}`}
              className={`break-all text-sm font-semibold text-accent-ink underline ${focus}`}>{release.version}</Link>
            {release.withdrawn && <Badge status="warning">{t.releaseDetail.withdrawn}</Badge>}
          </li>)}
          {found.releases.length === 0 && <li className="px-5 py-3.5 text-sm text-ink-3">{t.signingUI.unavailable}</li>}
        </ul> : <div role="alert" className="mt-4 rounded-xl border border-line bg-surface p-5">
          <p className="text-sm text-ink-2">{state.kind === "rateLimited" ? t.releaseDetail.rateLimited : t.appError.body}</p>
          <button type="button" onClick={() => setAttempt(n => n + 1)} className={`mt-4 rounded-lg border border-line px-4 py-2 text-sm text-ink ${focus}`}>{t.appError.retry}</button>
        </div>}
    </section>
  </main>;
}
