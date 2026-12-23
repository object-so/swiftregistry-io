"use client";

import { useEffect, useId, useRef, useState } from "react";
import Link from "next/link";
import { getDictionary } from "@/lib/i18n";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import type { components } from "@/lib/api/management";
import { Button } from "./Button";
import { Card } from "./Card";
import { Select } from "./Select";
import { useOrganizationDraft } from "./OrganizationDraft";

type Package = components["schemas"]["PackageBootstrap"];
export function PackageBootstrapForm({ locale, orgId, initialScope, owner, onCreated }: {
  locale: string; orgId: string; initialScope: string; owner: boolean; onCreated?: (pkg: Package) => void;
}) {
  const t = getDictionary(locale).dash.packageManagement;
  const c = t.prepare;
  const id = useId();
  const [scope, setScope] = useState(initialScope), [name, setName] = useState("");
  const [visibility, setVisibility] = useState<"private" | "public">("private");
  const [created, setCreated] = useState<Package | null>(null);
  const [pending, setPending] = useState(false), [uncertain, setUncertain] = useState(false);
  const [lost, setLost] = useState(false), [error, setError] = useState("");
  const alive = useRef(true), busy = useRef(false);
  useEffect(() => { alive.current = true; return () => { alive.current = false; }; }, []);
  useOrganizationDraft(pending || uncertain || (!created && (scope !== initialScope || Boolean(name) || visibility !== "private")));
  const params = { path: { id: orgId } };
  function accept(pkg: Package) {
    if (!alive.current) return;
    setCreated(pkg); setUncertain(false); setError(""); onCreated?.(pkg);
  }
  function failure(err: unknown) {
    if (!alive.current) return;
    if (err instanceof ApiError && [401, 404].includes(err.status)) {
      setLost(true); setScope(""); setName(""); setUncertain(false); setError(c.accessLost);
    } else setError(c.error);
  }
  async function checkExisting() {
    if (busy.current || lost) return;
    busy.current = true; setPending(true);
    try {
      const packages = await unwrap(createManagementClient(locale).GET("/api/orgs/{id}/packages", { params }));
      if (!alive.current) return;
      const match = packages.find(pkg => pkg.scope.toLowerCase() === scope.trim().toLowerCase() && pkg.name.toLowerCase() === name.trim().toLowerCase());
      if (match) accept(match);
      else { setUncertain(false); setError(c.error); }
    } catch (err) { failure(err); }
    finally { busy.current = false; if (alive.current) setPending(false); }
  }
  async function submit(event: React.FormEvent) {
    event.preventDefault();
    if (busy.current || lost || uncertain) return;
    busy.current = true; setPending(true); setError("");
    try {
      accept(await unwrap(createManagementClient(locale).POST("/api/orgs/{id}/packages", {
        // The shared client replaces this required schema header with a freshly fetched CSRF token.
        params: { ...params, header: { "X-CSRF-Token": "" } }, body: { scope: scope.trim(), name: name.trim(), visibility },
      })));
    } catch (err) {
      if (!alive.current) return;
      // A lost response can follow a committed creation; reconcile before another mutation.
      if (!(err instanceof ApiError) || err.status >= 500 || err.status === 409) {
        setUncertain(true); setError(c.uncertain);
      } else failure(err);
    } finally { busy.current = false; if (alive.current) setPending(false); }
  }
  const field = "mt-2 block w-full rounded-lg border border-line bg-surface px-4 py-3 text-ink";
  return <Card className="space-y-4">
    <h2 className="text-lg font-bold text-ink">{c.title}</h2>
    {created ? <div role="status" className="space-y-4">
      <p>{c.success}</p><p className="break-all font-mono">{created.scope}.{created.name} · {t[created.visibility]}</p>
      {!onCreated && <>{owner ? <Link className="inline-flex min-h-11 items-center text-accent-ink underline" href={`/${locale}/tokens?org=${encodeURIComponent(orgId)}`}>{c.tokens} →</Link> : <p>{c.ownerHelp}</p>}</>}
      <Link className="inline-flex min-h-11 items-center text-accent-ink underline" href={`/${locale}/dashboard/packages?org=${encodeURIComponent(orgId)}`}>{c.packages} →</Link>
    </div> : <form aria-label={c.title} onSubmit={event => void submit(event)} className="space-y-4" aria-busy={pending}>
      <p id={`${id}-help`} className="text-sm leading-relaxed text-ink-2">{c.help}</p>
      {error && <p role="alert" className="text-sm text-error">{error}</p>}
      <fieldset disabled={pending || lost || uncertain} className="space-y-4">
        <label className="block text-sm font-semibold">{c.scope}<input required maxLength={39} autoCapitalize="none" autoComplete="off" value={scope} onChange={event => setScope(event.target.value)} className={field} /></label>
        <label className="block text-sm font-semibold">{c.name}<input required maxLength={100} autoCapitalize="none" autoComplete="off" value={name} onChange={event => setName(event.target.value)} className={field} /></label>
        <div className="space-y-2">
          <label htmlFor={`${id}-visibility`} className="block text-sm font-semibold">{c.visibility}</label>
          <Select id={`${id}-visibility`} locale={locale} label={c.visibility} value={visibility} disabled={pending || lost || uncertain} onValueChange={value => setVisibility(value as "private" | "public")} options={[{ value: "private", label: t.private }, { value: "public", label: t.public }]} />
        </div>
        <Button className="min-h-11" type="submit" disabled={!scope.trim() || !name.trim()} aria-describedby={`${id}-help`}>{c.submit}</Button>
      </fieldset>
      {uncertain && <Button className="min-h-11" variant="secondary" disabled={pending || lost} onClick={() => void checkExisting()}>{c.check}</Button>}
    </form>}
  </Card>;
}
