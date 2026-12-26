"use client";

import { useCallback, useEffect, useId, useLayoutEffect, useRef, useState } from "react";
import Link from "next/link";
import { CodeBlock } from "./CodeBlock";
import { Button } from "./Button";
import { Card } from "./Card";
import { Badge } from "./Badge";
import { Select } from "./Select";
import { ConfirmationDialog } from "./ConfirmationDialog";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { useOrganizationDraft } from "./OrganizationDraft";
import { ServiceAccountManager, type ServiceAccountLabels } from "./ServiceAccountManager";
import type { components } from "@/lib/api/management";

type PackageCapability = components["schemas"]["TokenPackageCapability"];
type PackageChoice = Pick<components["schemas"]["OrgPackage"], "id" | "scope" | "name">;
type PackagePermission = "read" | "publish";

export interface TokenRow {
  id: string;
  name: string;
  scopes: string[];
  lastUsedAt?: string | null;
  revoked: boolean;
  packages?: PackageCapability[];
  expiresAt?: string | null;
  revokedAt?: string | null;
}

export interface TokenLabels {
  create: string;
  nameLabel: string;
  namePlaceholder: string;
  createdOnce: string;
  revoke: string;
  revoked: string;
  lastUsed: string;
  never: string;
  empty: string;
  scopes: string;
  errServer: string;
  copy: string;
  copied: string;
  failed: string;
  region: string;
  packages: string;
  packageSelection: string;
  packageAccess: string;
  read: string;
  publish: string;
  adminAccess: string;
  nameHelp: string;
  selectedCount: string;
  selectionHint: string;
  selectionChanged: string;
  resetSelection: string;
  noPackages: string;
  addPackage: string;
  packagesFailed: string;
  loading: string;
  retry: string;
  accessLost: string;
  errSelection: string;
  noPackageAccess: string;
  unavailablePackage: string;
  expiry: string;
  noExpiry: string;
  expiryHint: string;
  close: string;
  issued: string;
  cancel: string;
  revokeHelp: string;
}

/// 토큰 관리(#222) — 목록·발급(원본 1회 표시+복사)·폐기를 `POST/GET/DELETE /api/orgs/:orgId/tokens`(#277)로
/// 실연동한다. 원본 토큰은 발급 응답에만 담기고(CreatedToken 계약) 재조회 불가 — 로컬 state에도 별도
/// 보관하지 않고 발급 직후 한 번만 보여준다.
export function TokenManager({ locale, orgId, initial, initialPackages, initialAccounts, labels, serviceAccountLabels, preparePackageHref }: {
  locale: string; orgId: string; initial: TokenRow[]; initialPackages?: PackageChoice[] | null; initialAccounts?: components["schemas"]["ManagedServiceAccount"][] | null; labels: TokenLabels; serviceAccountLabels?: ServiceAccountLabels; preparePackageHref?: string;
}) {
  const [tokens, setTokens] = useState<TokenRow[]>(initial);
  const instanceID = useId();
  const [name, setName] = useState("");
  const [fetchedPackages, setPackages] = useState<PackageChoice[]>([]);
  const [fetchState, setPackageState] = useState<"loading" | "ready" | "error" | null>(null);
  // Onboarding updates the prop after a package is created, without remounting the draft.
  const packages = fetchState === null ? initialPackages ?? [] : fetchedPackages;
  const packageState = fetchState ?? (initialPackages === undefined ? "loading" : initialPackages === null ? "error" : "ready");
  const hasInitialPackages = initialPackages !== undefined;
  const [selected, setSelected] = useState<Record<string, PackagePermission>>({});
  const [created, setCreated] = useState<{ id: string; name: string; secret: string } | null>(null);
  const [pending, setPending] = useState(false);
  const [revokingID, setRevokingID] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [accessLost, setAccessLost] = useState(false);
  const [confirmation, setConfirmation] = useState<{ token: TokenRow; trigger: HTMLButtonElement } | null>(null);
  const root = useRef<HTMLDivElement>(null);
  const nameInput = useRef<HTMLInputElement>(null);
  const copyButton = useRef<HTMLButtonElement>(null);
  const listHeading = useRef<HTMLHeadingElement>(null);
  const alive = useRef(false), generation = useRef(0), packageRequest = useRef(0), busy = useRef(false);
  const mayRestoreFocus = useRef(false);
  const focusTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const count = Object.keys(selected).length;
  const packageByID = new Map(packages.map(pkg => [pkg.id, pkg]));
  const selectionChanged = Object.keys(selected).some(id => !packageByID.has(id));
  const canCreate = name.trim().length > 0 && name.trim().length <= 100 &&
    count > 0 && count <= 128 && !selectionChanged && packageState === "ready" &&
    !pending && revokingID === null && created === null;
  useOrganizationDraft(name !== "" || count > 0 || pending || revokingID !== null || created !== null || confirmation !== null);

  const handleAuthorization = useCallback((err: unknown): boolean => {
    if (!(err instanceof ApiError) || ![401, 403, 404].includes(err.status)) return false;
    generation.current++;
    packageRequest.current++;
    busy.current = false;
    setPending(false); setRevokingID(null);
    setAccessLost(true);
    setTokens([]); setPackages([]); setSelected({}); setName(""); setCreated(null); setConfirmation(null);
    if (err.status === 401) window.location.assign(`/${locale}/login`);
    return true;
  }, [locale]);

  const loadPackages = useCallback(async () => {
    const epoch = generation.current, request = ++packageRequest.current;
    setPackageState("loading");
    try {
      const data = await unwrap(createManagementClient(locale).GET("/api/orgs/{id}/packages", {
        params: { path: { id: orgId } },
      }));
      if (!alive.current || generation.current !== epoch || packageRequest.current !== request) return;
      if (!Array.isArray(data) || data.some(pkg => typeof pkg.id !== "string" || !pkg.id ||
        typeof pkg.scope !== "string" || typeof pkg.name !== "string")) throw new ApiError(502, undefined);
      setPackages(data); setPackageState("ready");
    } catch (err) {
      if (!alive.current || generation.current !== epoch || packageRequest.current !== request) return;
      if (!handleAuthorization(err)) setPackageState("error");
    }
  }, [locale, orgId, handleAuthorization]);

  useEffect(() => {
    alive.current = true;
    if (!hasInitialPackages) void loadPackages();
    const outside = (event: Event) => {
      if (event.target instanceof Node && !root.current?.contains(event.target) &&
        (event.type === "pointerdown" || event.target !== document.body)) mayRestoreFocus.current = false;
    };
    document.addEventListener("focusin", outside);
    document.addEventListener("pointerdown", outside);
    return () => {
      alive.current = false; generation.current++; packageRequest.current++;
      if (focusTimer.current) clearTimeout(focusTimer.current);
      document.removeEventListener("focusin", outside);
      document.removeEventListener("pointerdown", outside);
    };
  }, [loadPackages, hasInitialPackages]);

  useLayoutEffect(() => {
    if (created && alive.current && mayRestoreFocus.current) {
      // The one-time key must be committed before its copy control can receive focus.
      copyButton.current?.focus({ preventScroll: false });
    }
  }, [created]);

  function restoreFocus(target: () => HTMLElement | null, epoch: number) {
    if (focusTimer.current) clearTimeout(focusTimer.current);
    focusTimer.current = setTimeout(() => {
      const element = target();
      if (alive.current && generation.current === epoch && mayRestoreFocus.current &&
        element?.isConnected && !element.matches(":disabled")) element.focus({ preventScroll: true });
    }, 0);
  }

  async function create(event: React.FormEvent) {
    event.preventDefault();
    if (!canCreate || busy.current) return;
    const epoch = generation.current;
    busy.current = true;
    // Touch submission can leave BODY focused; later outside interactions still yield focus.
    mayRestoreFocus.current = document.activeElement === document.body || (root.current?.contains(document.activeElement) ?? false);
    setError(null); setPending(true);
    let keyIssued = false;
    const caps: PackageCapability[] = Object.entries(selected).map(([packageID, permission]) => ({ packageID, permission }));
    const scopes = caps.some(cap => cap.permission === "publish") ? ["package:read", "package:publish"] : ["package:read"];
    try {
      const data = await unwrap(createManagementClient(locale).POST("/api/orgs/{id}/tokens", {
        params: { path: { id: orgId } }, body: { name: name.trim(), scopes, packages: caps },
      }));
      if (!alive.current || generation.current !== epoch) return;
      setTokens(prev => [{
        id: data.id, name: data.name, scopes: data.scopes, packages: data.packages,
        lastUsedAt: null, expiresAt: data.expiresAt, revoked: false,
      }, ...prev]);
      setCreated({ id: data.id, name: data.name, secret: data.token });
      keyIssued = true;
      setName(""); setSelected({});
    } catch (err) {
      if (!alive.current || generation.current !== epoch) return;
      if (!handleAuthorization(err)) setError(err instanceof ApiError && err.status === 422 ? labels.errSelection : labels.errServer);
    } finally {
      if (alive.current && generation.current === epoch) {
        busy.current = false; setPending(false);
        if (!keyIssued) restoreFocus(() => nameInput.current, epoch);
      }
    }
  }

  async function revoke(token: TokenRow) {
    if (busy.current) return;
    const epoch = generation.current;
    busy.current = true; mayRestoreFocus.current = true;
    setConfirmation(null); setError(null); setRevokingID(token.id);
    try {
      await unwrap(createManagementClient(locale).DELETE("/api/orgs/{id}/tokens/{tokenId}", {
        params: { path: { id: orgId, tokenId: token.id } },
      }));
      if (!alive.current || generation.current !== epoch) return;
      setTokens(prev => prev.map(row => row.id === token.id ? { ...row, revoked: true } : row));
      setCreated(current => current?.id === token.id ? null : current);
    } catch (err) {
      if (!alive.current || generation.current !== epoch) return;
      if (!handleAuthorization(err)) setError(labels.errServer);
    } finally {
      if (alive.current && generation.current === epoch) {
        busy.current = false; setRevokingID(null); restoreFocus(() => listHeading.current, epoch);
      }
    }
  }

  function cancelRevoke() {
    const trigger = confirmation?.trigger;
    setConfirmation(null); mayRestoreFocus.current = true;
    restoreFocus(() => trigger ?? null, generation.current);
  }

  if (accessLost) return <div ref={root} className="space-y-4">
    <p role="alert" className="text-sm text-ink-2">{labels.accessLost}</p>
    <Button variant="secondary" className="min-h-11" onClick={() => window.location.reload()}>{labels.retry}</Button>
  </div>;

  return <><div ref={root} className="flex flex-col gap-6">
    {created && <Card className="min-w-0">
      <div className="flex items-start justify-between gap-4">
        <div className="min-w-0">
          <p className="break-words text-sm font-semibold text-ink">{created.name}</p>
          <p role="status" className="mt-2 text-sm text-ink-2">{labels.createdOnce}</p>
        </div>
        <Button variant="secondary" className="min-h-11 shrink-0" onClick={() => {
          setCreated(null); nameInput.current?.focus({ preventScroll: true });
        }}>{labels.close}</Button>
      </div>
      <div className="mt-4"><CodeBlock className="[&_button]:min-h-11 [&_button]:min-w-11" copyButtonRef={copyButton} code={created.secret} copyLabel={labels.copy} copiedLabel={labels.copied}
        failedLabel={labels.failed} regionLabel={labels.region} /></div>
    </Card>}
    <Card>
      <form onSubmit={create} className="flex flex-col gap-5" aria-busy={pending}>
        <h2 className="text-base font-semibold text-ink">{labels.create}</h2>
        <div className="flex max-w-lg flex-col gap-2">
          <label htmlFor={instanceID + "-name"} className="text-sm font-semibold text-ink-2">{labels.nameLabel}</label>
          <input id={instanceID + "-name"} ref={nameInput} value={name} onChange={event => setName(event.target.value)} maxLength={100}
            disabled={pending || revokingID !== null} placeholder={labels.namePlaceholder}
            aria-describedby={instanceID + "-name-help"} className="min-h-11 w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink placeholder:text-ink-3 focus:border-line-strong focus:outline-none" />
          <span id={instanceID + "-name-help"} className="text-xs text-ink-2">{labels.nameHelp}</span>
        </div>
        <fieldset className="min-w-0" disabled={pending || revokingID !== null} aria-describedby={instanceID + "-selection-help"}>
          <legend className="mb-3 text-sm font-semibold text-ink-2">{labels.packageSelection}</legend>
          {packageState === "loading" ? <p role="status" className="text-sm text-ink-2">{labels.loading}</p> :
            packageState === "error" ? <div className="space-y-3">
              <p role="alert" className="text-sm text-error">{labels.packagesFailed}</p>
              <Button type="button" variant="secondary" className="min-h-11" onClick={() => void loadPackages()}>{labels.retry}</Button>
            </div> : packages.length === 0 ? <div className="space-y-3">
              <p className="text-sm text-ink-2">{labels.noPackages}</p>
              <Link href={preparePackageHref ?? `/${locale}/dashboard/packages/new?org=${encodeURIComponent(orgId)}`} className="inline-flex min-h-11 items-center font-semibold text-accent-ink hover:underline">{labels.addPackage} →</Link>
            </div> : <ul className="max-h-96 divide-y divide-line overflow-y-auto rounded-lg border border-line">
              {packages.map(pkg => {
                const packageName = `${pkg.scope}.${pkg.name}`;
                return <li key={pkg.id} className="flex flex-col gap-2 px-4 py-3 sm:flex-row sm:items-center sm:justify-between sm:gap-4">
                  <label className="flex min-h-11 min-w-0 flex-1 cursor-pointer items-center gap-3">
                    <input type="checkbox" aria-label={packageName} checked={selected[pkg.id] !== undefined}
                      disabled={pending || revokingID !== null || (!selected[pkg.id] && count >= 128)}
                      onChange={event => {
                        const checked = event.target.checked;
                        setSelected(previous => {
                          const next = { ...previous };
                          if (checked) next[pkg.id] = "read"; else delete next[pkg.id];
                          return next;
                        });
                      }} className="size-4 shrink-0 accent-accent" />
                    <span className="min-w-0 break-all text-sm text-ink">{packageName}</span>
                  </label>
                  {selected[pkg.id] && <Select locale={locale} label={`${labels.packageAccess}: ${packageName}`}
                    value={selected[pkg.id]} className="min-h-11 w-full sm:w-48"
                    options={[{ value: "read", label: labels.read }, { value: "publish", label: labels.publish }]}
                    onValueChange={value => {
                      if (value !== "read" && value !== "publish") return;
                      setSelected(previous => previous[pkg.id] ? { ...previous, [pkg.id]: value } : previous);
                    }} disabled={pending || revokingID !== null} />}
                </li>;
              })}
            </ul>}
          <p id={instanceID + "-selection-help"} className="mt-3 text-sm text-ink-2">{labels.selectedCount.replace("{count}", String(count))}</p>
          {selectionChanged && <div className="mt-3 space-y-2">
            <p role="alert" className="text-sm text-error">{labels.selectionChanged}</p>
            <Button type="button" variant="secondary" className="min-h-11" onClick={() => setSelected({})}>{labels.resetSelection}</Button>
          </div>}
        </fieldset>
        <p className="text-sm text-ink-2">{labels.selectionHint}</p>
        <p className="text-xs text-ink-2">{labels.expiryHint}</p>
        {error && <p role="alert" className="text-sm text-error">{error}</p>}
        <div><Button type="submit" className="min-h-11" disabled={!canCreate}>{labels.create}</Button></div>
      </form>
    </Card>
    <section aria-labelledby={instanceID + "-list-heading"} className="min-w-0">
      <h2 id={instanceID + "-list-heading"} ref={listHeading} tabIndex={-1} className="mb-4 text-base font-semibold text-ink">{labels.issued}</h2>
      {tokens.length === 0 ? <p className="text-sm text-ink-2">{labels.empty}</p> :
        <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {tokens.map(token => <li key={token.id} className="flex flex-col gap-4 p-5 sm:flex-row sm:items-start sm:justify-between">
            <div className="min-w-0 flex-1 space-y-3">
              <div className="flex flex-wrap items-center gap-2">
                <span className="break-all text-sm font-semibold text-ink">{token.name}</span>
                {token.revoked && <Badge status="neutral">{labels.revoked}</Badge>}
              </div>
              <p className="break-words text-xs text-ink-2">{labels.scopes}: {token.scopes.join(", ")}</p>
              <div className="text-sm text-ink-2">
                <span className="font-semibold">{labels.packages}</span>
                {(token.packages ?? []).length === 0 ? <p className="mt-1">{labels.noPackageAccess}</p> :
                  <ul className="mt-2 space-y-2">{token.packages!.map(cap => {
                    const pkg = packageByID.get(cap.packageID);
                    const permission = cap.permission === "admin" ? labels.adminAccess : cap.permission === "publish" ? labels.publish : labels.read;
                    return <li key={cap.packageID} className="flex flex-wrap justify-between gap-x-4 gap-y-1">
                      <span className="min-w-0 break-all">{pkg ? `${pkg.scope}.${pkg.name}` : labels.unavailablePackage}</span>
                      <span className="shrink-0">{permission}</span>
                    </li>;
                  })}</ul>}
              </div>
              <p className="text-xs text-ink-2">{labels.lastUsed}: {token.lastUsedAt ?
                new Date(token.lastUsedAt).toLocaleDateString(locale, { timeZone: "UTC" }) : labels.never}
                {" · "}{labels.expiry}: {token.expiresAt ? new Date(token.expiresAt).toLocaleDateString(locale, { timeZone: "UTC" }) : labels.noExpiry}</p>
            </div>
            {!token.revoked && <Button variant="secondary" className="min-h-11 self-start"
              disabled={pending || revokingID !== null} aria-label={`${labels.revoke}: ${token.name}`}
              onClick={event => setConfirmation({ token, trigger: event.currentTarget })}>{labels.revoke}</Button>}
          </li>)}
        </ul>}
    </section>
    {confirmation && <ConfirmationDialog label={labels.revoke} onCancel={cancelRevoke}>
      <h2 className="font-semibold text-ink">{labels.revoke}: {confirmation.token.name}</h2>
      <p className="mt-3 text-sm text-ink-2">{labels.revokeHelp}</p>
      <div className="mt-5 flex flex-wrap justify-end gap-3">
        <Button variant="secondary" className="min-h-11" onClick={cancelRevoke}>{labels.cancel}</Button>
        <Button className="min-h-11" onClick={() => void revoke(confirmation.token)}>{labels.revoke}</Button>
      </div>
    </ConfirmationDialog>}
  </div>
    {serviceAccountLabels && <ServiceAccountManager initial={initialAccounts} key={`${locale}:${orgId}`} locale={locale} orgID={orgId} packages={packages} packageState={packageState}
      onReloadPackages={loadPackages} labels={serviceAccountLabels} copyLabels={{ copy: labels.copy, copied: labels.copied, failed: labels.failed, region: labels.region }} onAccessLost={handleAuthorization} />}
  </>;
}
