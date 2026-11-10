"use client";
import { useState } from "react";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { createManagementClient } from "@/lib/api/client";
import { Card } from "./Card";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";

type State = components["schemas"]["ReleaseLifecycleState"];
const inputClass = "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink";
export function ReleaseLifecycle({ orgID, owner, locale, labels: t }: {
  orgID: string; owner: boolean; locale: string; labels: Dictionary["signingUI"];
}) {
  const [release, setRelease] = useState<State | null>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [draft, setDraft] = useState(false);
  useOrganizationDraft(draft || pending);
  function failure(status: number) {
    if (status === 401) window.location.assign(`/${locale}/login`);
    return status === 404 ? t.errors.notFound : status === 409 ? t.errors.conflict
      : [400, 413, 422].includes(status) ? t.errors.invalid : t.errors.server;
  }
  async function lookup(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!owner || pending) return;
    const fields = new FormData(e.currentTarget);
    const path = { id: orgID, scope: String(fields.get("scope")), name: String(fields.get("name")), version: String(fields.get("version")) };
    setRelease(null); setError(""); setPending(true);
    try {
      const { data, response } = await createManagementClient(locale).GET("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}", { params: { path } });
      if (response.ok && data) { setRelease(data); setDraft(false); }
      else setError(failure(response.status));
    } catch { setError(t.errors.server); }
    finally { setPending(false); }
  }
  async function change() {
    if (!owner || pending || !release) return;
    const { scope, name, version } = release;
    setPending(true); setError("");
    try {
      const { data, response } = await createManagementClient(locale).PATCH("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}", {
        params: { path: { id: orgID, scope, name, version } }, body: { isYanked: !release.isYanked },
      });
      if (response.ok && data) setRelease(data);
      else { setRelease(null); setError(failure(response.status)); }
    } catch { setRelease(null); setError(t.errors.server); }
    finally { setPending(false); }
  }
  return <Card className="space-y-4">
    <h2 className="font-bold text-ink">{t.lifecycle.title}</h2>
    <p className="text-sm text-ink-2">{t.lifecycle.help}</p>
    {!owner && <p>{t.ownerOnly}</p>}
    {error && <p role="alert" className="text-error">{error}</p>}
    <form onSubmit={lookup} onChange={() => setDraft(true)}>
      <fieldset disabled={!owner || pending} className="space-y-3">
        {(["scope", "name", "version"] as const).map(field => <label key={field} className="block">
          {t.lifecycle[field]}<input name={field} required className={inputClass} />
        </label>)}
        <Button type="submit">{t.lifecycle.load}</Button>
      </fieldset>
    </form>
    {pending && <p role="status">{t.loading}</p>}
    {release && <div className="space-y-3">
      <p className="break-all font-mono text-sm">{release.scope}/{release.name}@{release.version}</p>
      <p role="status">{release.isYanked ? t.lifecycle.yanked : t.lifecycle.available}</p>
      <Button variant="secondary" disabled={!owner || pending} onClick={change}>{release.isYanked ? t.lifecycle.restore : t.lifecycle.yank}</Button>
    </div>}
  </Card>;
}
