"use client";
import { useEffect, useRef, useState } from "react";
import type { Dictionary } from "@/lib/i18n";
import { dashboardRequest } from "@/lib/api/dashboard-signing";
import { Button } from "./Button";
import { Card } from "./Card";
import { useOrganizationDraft } from "./OrganizationDraft";

export function CertificateIssuance({ orgID, locale, t, refresh }: { orgID: string; locale: string; t: Dictionary["signingUI"]; refresh: () => Promise<void> }) {
  const [csr, setCSR] = useState(""), [pending, setPending] = useState(false), [message, setMessage] = useState(""), [error, setError] = useState("");
  const [reading, setReading] = useState(false);
  const revision = useRef(0), active = useRef(true);
  useEffect(() => { active.current = true; return () => { active.current = false; revision.current++; }; }, []);
  useOrganizationDraft(Boolean(csr) || pending || reading);
  async function submit(root = false) {
    if (pending) return;
    if (!root && (!csr.includes("-----BEGIN CERTIFICATE REQUEST-----") || csr.includes("PRIVATE KEY") || new TextEncoder().encode(csr).length > 65536)) { setError(t.errors.invalid); return; }
    setPending(true); setMessage(""); setError("");
    const submitted = revision.current;
    try {
      await dashboardRequest(locale, `/api/orgs/${encodeURIComponent(orgID)}/signing/${root ? "trust-roots/registry-ca" : "csr"}`, root ? {} : { csrPEM: csr });
      if (!active.current) return;
      setMessage(root ? t.caApproved : t.csrPending);
      if (!root && submitted === revision.current) setCSR("");
      await refresh();
    } catch { if (active.current) setError(t.errors.server); }
    finally { if (active.current) setPending(false); }
  }
  return <Card className="space-y-4">
    <h2 className="font-bold text-ink">{t.csrTitle}</h2><p className="text-sm text-ink-2">{t.csrHelp}</p>
    <pre className="overflow-x-auto rounded-lg border border-line bg-canvas p-4 text-xs text-ink-2"><code>{'openssl ecparam -genkey -name prime256v1 -noout -out signing.key\nopenssl req -new -key signing.key -out signing.csr -subj "/CN=ignored"'}</code></pre>
    <form className="space-y-4" onSubmit={event => { event.preventDefault(); void submit(); }}>
      <label className="block text-sm">{t.csrFile}<input className="mt-2 block w-full text-sm" type="file" accept=".csr,.pem" disabled={pending} onChange={async event => {
        const selected = ++revision.current;
        setReading(false); setError(""); const file = event.target.files?.[0]; if (!file) return;
        if (file.size > 65536) { setError(t.errors.invalid); return; }
        setReading(true);
        try {
          const text = await file.text();
          if (!active.current || selected !== revision.current) return;
          if (!text.includes("-----BEGIN CERTIFICATE REQUEST-----") || text.includes("PRIVATE KEY")) { setError(t.errors.invalid); return; }
          setCSR(text);
        } catch { if (active.current && selected === revision.current) setError(t.errors.invalid); }
        finally { if (active.current && selected === revision.current) setReading(false); }
      }} /></label>
      <label className="block text-sm">{t.csrPEM}<textarea required autoComplete="off" className="mt-2 min-h-32 w-full rounded-lg border border-line bg-surface p-3 font-mono text-xs" value={csr} onChange={event => { revision.current++; setReading(false); setCSR(event.target.value); }} /></label>
      <Button type="submit" disabled={pending || !csr.includes("-----BEGIN CERTIFICATE REQUEST-----") || csr.includes("PRIVATE KEY")}>{t.csrSubmit}</Button>
    </form>
    <p className="text-sm text-ink-2">{t.caApprovalHelp}</p><Button variant="secondary" disabled={pending} onClick={() => submit(true)}>{t.approveCA}</Button>
    {message && <p role="status" className="text-success">{message}</p>}{error && <p role="alert" className="text-error">{error}</p>}
  </Card>;
}
