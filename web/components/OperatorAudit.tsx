"use client";

import { useEffect, useRef, useState } from "react";
import type { components } from "@/lib/api/management";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorAuditSearch } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { getDictionary, type Dictionary } from "@/lib/i18n";
import { validOperatorReason } from "./operatorReason";
import { Button } from "./Button";

type AuditItem = components["schemas"]["OperatorAuditItem"];
type Copy = Dictionary["operatorAuth"]["audit"];

export function OperatorAudit({ locale, operatorID, labels, canExport }: { locale: string; operatorID: string; labels: Copy; canExport: boolean }) {
  const [items, setItems] = useState<AuditItem[] | null>(null);
  const [error, setError] = useState<"denied" | "failed" | null>(null);
  const [search, setSearch] = useState<OperatorAuditSearch | undefined>();
  const [revision, setRevision] = useState(0);
  const [reasonInput, setReason] = useState<string>();
  const reason = reasonInput ?? "";
  const [exportStatus, setExportStatus] = useState<"notFound" | "conflict" | "pending" | "failed" | "unconfirmed" | { operationID: string } | null>(null);
  const exportRequest = useRef<AbortController | null>(null);

  useEffect(() => () => {
    exportRequest.current?.abort();
    exportRequest.current = null;
  }, [operatorID, canExport, locale]);

  const exportLocked = exportStatus === "pending" || exportStatus === "unconfirmed";

  async function downloadAudit() {
    const normalized = reason.trim();
    if (!canExport || exportLocked || exportRequest.current || !validOperatorReason(reason)) return;
    const controller = new AbortController();
    exportRequest.current = controller;
    const context = { signal: controller.signal, expectedOperatorID: operatorID };
    const action = { kind: "exportAudit", reason: normalized };
    let submitted = false;
    setExportStatus("pending");
    try {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/action/options", "POST", action, context);
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, controller.signal);
      controller.signal.throwIfAborted();
      submitted = true;
      const result = await operatorRequest<{ auditExport: AuditItem[]; operationID: string }>(
        locale, "/api/operator/auth/action", "POST", { action, locale, credential }, context);
      controller.signal.throwIfAborted();
      if (!Array.isArray(result.auditExport) || typeof result.operationID !== "string" ||
          !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(result.operationID)) {
        throw new Error("Invalid audit export");
      }
      const url = URL.createObjectURL(new Blob([JSON.stringify(result, null, 2)], { type: "application/json" }));
      try {
        const link = document.createElement("a");
        link.href = url;
        link.download = `operator-audit-${result.operationID}.json`;
        link.click();
      } finally { window.setTimeout(() => URL.revokeObjectURL(url), 1000); }
      setReason(undefined);
      setExportStatus({ operationID: result.operationID });
    } catch (error) {
      if (!controller.signal.aborted) {
        if (error instanceof ApiError && [401, 403].includes(error.status)) {
          setItems(null);
          setError("denied");
          setExportStatus(null);
        } else if (submitted && error instanceof ApiError && [404, 409].includes(error.status)) {
          setExportStatus(error.status === 404 ? "notFound" : "conflict");
        } else {
          setExportStatus(submitted ? "unconfirmed" : "failed");
        }
      }
    } finally {
      if (exportRequest.current === controller) exportRequest.current = null;
    }
  }

  useEffect(() => {
    const controller = new AbortController();
    function load() {
      setItems(null);
      setError(null);
      void operatorRequest<AuditItem[]>(locale, "/api/operator/auth/audit", "GET", undefined,
        { expectedOperatorID: operatorID, signal: controller.signal, ...(search ? { auditSearch: search } : {}) })
        .then(rows => { if (!controller.signal.aborted) setItems(rows); })
        .catch(error => {
          if (!controller.signal.aborted) setError(error instanceof ApiError && [401, 403].includes(error.status) ? "denied" : "failed");
        });
    }
    load();
    return () => controller.abort();
  }, [locale, operatorID, revision, search]);

  return <section id="operator-audit" aria-labelledby="operator-audit-title" className="rounded-[14px] border border-line bg-panel p-4 sm:p-6">
    <h2 id="operator-audit-title" className="mb-4 text-lg font-bold text-ink">{labels.title}</h2>
    {error !== "denied" && <form className="mb-4 grid gap-3 sm:grid-cols-2" onSubmit={event => {
      event.preventDefault();
      const fields = new FormData(event.currentTarget);
      const action = String(fields.get("action")).trim();
      const subjectID = String(fields.get("subjectID")).trim();
      setSearch({ action: action || undefined, subjectID: subjectID || undefined });
    }}>
      <label className="flex min-w-0 flex-col gap-1 text-sm">{labels.searchAction}
        <input name="action" maxLength={96} pattern={"[A-Za-z0-9._\\-]+"} className="sr-control min-h-12 w-full rounded-lg border border-line bg-surface px-3" />
      </label>
      <label className="flex min-w-0 flex-col gap-1 text-sm">{labels.searchSubject}
        <input name="subjectID" maxLength={36} pattern="[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
          className="sr-control min-h-12 w-full rounded-lg border border-line bg-surface px-3" />
      </label>
      <Button type="submit" variant="secondary" className="min-h-12 justify-self-start sm:col-span-2">{labels.search}</Button>
    </form>}
    {canExport && items !== null && !error && <form className="mb-4 flex flex-col gap-2" onSubmit={event => { event.preventDefault(); void downloadAudit(); }}>
      <p className="text-sm text-ink-2">{labels.exportScope}</p>
      <label className="flex flex-col gap-2">{labels.exportReason}
        <input className="rounded-lg border border-line bg-surface px-3 py-2" value={reason} maxLength={500}
          onChange={event => {
            setReason(event.target.value);
            if (!exportLocked) setExportStatus(null);
          }} disabled={exportLocked} required />
      </label>
      {reasonInput !== undefined && !validOperatorReason(reason) && <p role="alert">{getDictionary(locale).operatorAuth.reasonInvalid}</p>}
      <Button type="submit" variant="secondary" className="self-start"
        disabled={!validOperatorReason(reason) || exportLocked}>{labels.download}</Button>
      {exportStatus && (typeof exportStatus === "string"
        ? <p role={exportStatus === "pending" ? "status" : "alert"}>{labels.exportStatus[exportStatus]}</p>
        : <p role="status" className="text-sm text-ink-2">
            {labels.exportStatus.prepared} <code className="break-all" translate="no">{exportStatus.operationID}</code>
          </p>)}
    </form>}
    {error ? <div role="alert">
      <p>{labels[error]}</p>
      {error === "failed" && <Button variant="secondary" onClick={() => setRevision(value => value + 1)}>{labels.retry}</Button>}
    </div> : items === null ? <p role="status">{labels.loading}</p> : !items.length ? <p>{search?.action || search?.subjectID ? labels.searchEmpty : labels.empty}</p> :
      <div className="overflow-x-auto" tabIndex={0} role="region" aria-label={labels.title}>
        <table className="w-full text-left text-sm">
          <thead><tr>{[labels.time, labels.action, labels.actor, labels.subject, labels.outcome].map(label =>
            <th key={label} scope="col" className="whitespace-nowrap px-3 py-2">{label}</th>)}</tr></thead>
          <tbody>{items.map(item => <tr key={item.id} className="border-t border-line">
            <td className="whitespace-nowrap px-3 py-2"><time dateTime={item.createdAt}>{new Date(item.createdAt).toLocaleString(locale)}</time></td>
            <td className="px-3 py-2">{item.action}</td>
            <td className="whitespace-nowrap px-3 py-2">{item.actorID ?? "—"}</td>
            <td className="whitespace-nowrap px-3 py-2">{item.subjectID ?? "—"}</td>
            <td className="px-3 py-2">{item.outcome}</td>
          </tr>)}</tbody>
        </table>
      </div>}
  </section>;
}
