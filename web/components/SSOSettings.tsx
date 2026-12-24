"use client";

import { useState } from "react";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import type { components } from "@/lib/api/management";
import { Button } from "./Button";
import { useOrganizationDraft } from "./OrganizationDraft";

export type SSOConfiguration = components["schemas"]["OrganizationSSOSettings"];
type Labels = Record<string, string>;
const field = "mt-2 w-full rounded-lg border border-line bg-bg px-3 py-2 text-sm text-ink focus-visible:outline-accent";

export function SSOSettings({ locale, orgID, initial, labels: t, limited = false }: {
  locale: string; orgID: string; initial: SSOConfiguration; labels: Labels; limited?: boolean;
}) {
  const [config, setConfig] = useState(initial), [editing, setEditing] = useState(false);
  const [busy, setBusy] = useState(false), [error, setError] = useState(""), [saved, setSaved] = useState(false);
  const [dirty, setDirty] = useState(false);
  useOrganizationDraft(busy || (editing && dirty));
  async function save(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault(); const data = new FormData(event.currentTarget);
    setBusy(true); setError(""); setSaved(false);
    try {
      const secret = String(data.get("client_secret") ?? "");
      const next = await accountRequest<SSOConfiguration>(locale, `/api/orgs/${orgID}/sso`, "PUT", {
        protocol: "oidc", enabled: data.get("enabled") === "on", enforced: data.get("enforced") === "on",
        issuer: data.get("issuer"), client_id: data.get("client_id"), discovery_url: data.get("discovery_url"),
        allowed_domains: String(data.get("allowed_domains") ?? "").split(",").map(v => v.trim().toLowerCase()).filter(Boolean),
        ...(secret ? { client_secret: secret } : {}),
      });
      setConfig(next); setSaved(true); setEditing(false); setDirty(false);
    } catch (err) {
      const body = err instanceof ApiError ? err.body : null;
      const type = body && typeof body === "object" && "type" in body ? body.type : undefined;
      setError(type === "https://swiftregistry.io/problems/sso-emergency-preparation-required" ? t.preparationRequired
        : type === "https://swiftregistry.io/problems/organization-owners-changed" ? t.ownersChanged
        : err instanceof ApiError && err.status === 403 ? t.upgrade : t.error);
    }
    finally { setBusy(false); }
  }
  return <div className="mt-5 max-w-[820px]">
    {limited && <p role="status" className="mb-4 text-sm text-ink-2">{t.upgrade}</p>}
    {error && !editing && <p role="alert" className="mb-4 text-sm text-error">{error}</p>}
    {saved && <p role="status" className="mb-4 text-sm text-ink-2">{t.saved}</p>}
    <div className="grid gap-3.5 md:grid-cols-2">
      <section className="rounded-2xl border border-line bg-surface p-5"><div className="flex justify-between gap-3"><h2 className="text-sm font-bold text-ink">SAML 2.0</h2><span className="text-xs text-ink-3">{t.unsupported}</span></div><p className="mt-2 text-xs leading-relaxed text-ink-2">{t.samlHelp}</p></section>
      <section className="rounded-2xl border border-line bg-surface p-5"><div className="flex justify-between gap-3"><h2 className="text-sm font-bold text-ink">OIDC</h2><span className="text-xs text-ink-3">{config.enabled ? t.active : t.inactive}</span></div><p className="mt-2 text-xs text-ink-2">{t.oidcHelp}</p><button type="button" disabled={limited} onClick={() => { setEditing(!editing); setDirty(false); }} aria-expanded={editing} className="mt-4 rounded-lg border border-line px-3.5 py-2 text-xs text-ink hover:bg-elevated disabled:opacity-50">{t.configure}</button></section>
    </div>
    {editing && <form onSubmit={save} onChange={() => setDirty(true)} className="mt-4 space-y-4 rounded-2xl border border-line bg-surface p-5">
      <h2 className="font-semibold text-ink">{t.configure}</h2>
      {(["issuer", "discovery_url", "client_id"] as const).map(name => <label key={name} className="block text-xs text-ink-2">{t[name]}<input className={field} name={name} defaultValue={config[name]} type={name === "client_id" ? "text" : "url"} required maxLength={name === "client_id" ? 256 : name === "issuer" ? 2048 : 4096} /></label>)}
      <label className="block text-xs text-ink-2">{t.client_secret}<input className={field} name="client_secret" type="password" autoComplete="new-password" maxLength={8192} /><span className="mt-1 block text-ink-3">{config.has_client_secret ? t.secretStored : t.secretHelp}</span></label>
      <label className="block text-xs text-ink-2">{t.domains}<input className={field} name="allowed_domains" defaultValue={config.allowed_domains.join(", ")} required /></label>
      <label className="flex items-center gap-2 text-sm text-ink"><input type="checkbox" name="enabled" defaultChecked={config.enabled} />{t.enable}</label>
      <label className="flex items-center gap-2 text-sm text-ink"><input type="checkbox" name="enforced" defaultChecked={config.enforced} aria-describedby={`${orgID}-sso-preparation`} />{t.enforce}</label>
      {error && <p role="alert" className="rounded-lg border border-error/20 bg-error/5 p-4 text-sm leading-relaxed text-error">{error}</p>}
      <Button type="submit" disabled={busy}>{busy ? t.saving : t.save}</Button>
    </form>}
    <div id={`${orgID}-sso-preparation`} role="note" className="mt-4 rounded-2xl border border-line bg-surface p-5 text-sm leading-relaxed text-ink-2">
      <p>{t.emergencyPreparation}</p>
      <a href={`/${locale}/account`} className="mt-2 inline-flex min-h-11 items-center text-accent-ink hover:underline">{t.account}</a>
    </div>
    <section className="mt-4 divide-y divide-line overflow-hidden rounded-2xl border border-line bg-surface">
      <div className="px-5 py-4"><h2 className="text-xs font-semibold text-ink">{t.domainVerification}</h2><p className="mt-1 break-words text-xs text-ink-3">{config.verified_domain ?? t.unverified}</p><p className="mt-1 text-xs text-ink-3">{t.domainHelp}</p></div>
      <div className="flex items-center justify-between gap-4 px-5 py-4"><div><h2 className="text-xs font-semibold text-ink">{t.enforce}</h2><p className="mt-1 text-xs text-ink-3">{t.enforceHelp}</p></div><span className="shrink-0 text-xs text-ink-2">{config.enforced ? t.active : t.inactive}</span></div>
      <div className="px-5 py-4"><h2 className="text-xs font-semibold text-ink">{t.recovery}</h2><p className="mt-1 text-xs leading-relaxed text-ink-3">{t.recoveryHelp}</p><a href={`/${locale}/account`} className="mt-2 inline-block text-xs text-accent-ink hover:underline">{t.account}</a></div>
    </section>
  </div>;
}
