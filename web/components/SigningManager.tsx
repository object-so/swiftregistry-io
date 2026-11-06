"use client";
import { Select } from "./Select";
import { useEffect, useState } from "react";
import Link from "next/link";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import type { OrgMembership } from "@/lib/api/orgs";
import { createManagementClient } from "@/lib/api/client";
import { CertificateIssuance } from "./CertificateIssuance";
import { ReleaseLifecycle } from "./ReleaseLifecycle";
import { Card } from "./Card";
import { Button } from "./Button";
import { Badge, type BadgeStatus } from "./Badge";

type Certificate = components["schemas"]["SigningCertificate"];
type Approval = components["schemas"]["SigningCertificateRequest"];
type Root = components["schemas"]["SigningTrustRoot"];
type Policy = components["schemas"]["PackageSigningPolicy"];
type Labels = Dictionary["signingUI"];
type View = "overview" | "certificates" | "trustRoots";
const inputClass =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink focus-visible:outline-2 focus-visible:outline-accent";
const statusColor: Record<Certificate["status"], BadgeStatus> = {
  active: "success",
  revoked: "error",
  blocked: "error",
};
const severityColor: Record<Certificate["diagnostic"]["severity"], BadgeStatus> = {
  OK: "success",
  경고: "warning",
  오류: "error",
};
const orgStorageKey = "signing.org";
export function signingError(status: number, t: Labels, locale: string) {
  if (status === 401) window.location.assign(`/${locale}/login`);
  return status === 404
    ? t.errors.notFound
    : status === 409
      ? t.errors.conflict
      : [400, 413, 422].includes(status)
        ? t.errors.invalid
        : t.errors.server;
}
export function SigningManager({
  locale,
  labels: t,
  orgs,
  view,
  initialOrg,
}: {
  locale: string;
  labels: Labels;
  orgs: OrgMembership[];
  view: View;
  initialOrg?: string;
}) {
  // 지금 보는 조직은 항상 URL(?org=)과 탭 저장소에 적혀 있다 — 어떤 경로로 정해졌든(주소, 선택, 복원) 아래의 한
  // effect 가 맞춘다. 주소에 조직이 없는 진입(사이드바 링크 등)에서 첫 조직으로 조용히 바뀌면 다른 조직의 서명
  // 자료를 고치게 되므로, 그때는 저장된 조직을 먼저 되살린다. 저장소는 마운트 뒤에만 읽는다.
  const valid = (id?: string | null) => (orgs.some((o) => o.id === id) ? id! : null);
  const [orgID, setOrgID] = useState(valid(initialOrg) ?? (orgs.length === 1 ? orgs[0].id : ""));
  useEffect(() => {
    if (!orgID) {
      if (orgs.length === 0) return;
      let stored: string | null = null;
      try {
        stored = sessionStorage.getItem(orgStorageKey);
      } catch {
        // 저장소 비활성
      }
      setOrgID(valid(stored) ?? orgs[0].id);
      return;
    }
    try {
      sessionStorage.setItem(orgStorageKey, orgID);
    } catch {
      // 저장소 비활성 — 선택은 주소로만 유지된다.
    }
    window.history.replaceState(null, "", `?org=${encodeURIComponent(orgID)}`);
    // orgs 는 서버가 준 목록이라 렌더 사이에 바뀌지 않는다.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [orgID]);
  const org = orgs.find((o) => o.id === orgID);
  if (orgs.length > 0 && !orgID)
    return (
      <p role="status" className="mt-8 text-ink-2">
        {t.loading}
      </p>
    );
  if (!org) return <p className="mt-8 text-ink-2">{t.noOrg}</p>;
  return (
    <div className="mt-8 space-y-6">
      <label className="block text-sm text-ink-2">
        {t.organization}
        <Select locale={locale} label={t.organization} className={inputClass} value={orgID} onValueChange={setOrgID}
          options={orgs.map(o => ({ value: o.id, label: o.name }))} />
      </label>
      <Workspace key={orgID} org={org} locale={locale} t={t} view={view} />
    </div>
  );
}
function Workspace({ org, locale, t, view }: { org: OrgMembership; locale: string; t: Labels; view: View }) {
  const [certs, setCerts] = useState<Certificate[]>([]),
    [roots, setRoots] = useState<Root[]>([]);
  const [requests, setRequests] = useState<Approval[]>([]);
  const [ready, setReady] = useState(false);
  const [loading, setLoading] = useState(true),
    [pending, setPending] = useState(false),
    [error, setError] = useState("");
  const owner = org.role === "owner";
  // 화면에 필요한 목록만 읽는다 — 인증서 화면이 신뢰 루트 조회의 실패 때문에 가려지지 않게.
  async function load(): Promise<number | null> {
    const client = createManagementClient(locale);
    const path = { params: { path: { id: org.id } } };
    const [c, r, q] = await Promise.all([
      view === "trustRoots" ? null : client.GET("/api/orgs/{id}/signing/certificates", path),
      view === "certificates" ? null : client.GET("/api/orgs/{id}/signing/trust-roots", path),
      owner && view === "certificates" ? client.GET("/api/orgs/{id}/signing/certificate-requests", path) : null,
    ]);
    const failed = [c, r, q].find((x) => x && !(x.response.ok && x.data));
    if (failed) return failed.response.status;
    setCerts(c?.data ?? []);
    setRoots(r?.data ?? []);
    setRequests(q?.data ?? []);
    return null;
  }
  useEffect(() => {
    let active = true;
    load()
      .then((status) => {
        if (!active) return;
        if (status === null) setReady(true);
        else setError(signingError(status, t, locale));
      })
      .catch(() => {
        if (active) setError(t.errors.server);
      })
      .finally(() => {
        if (active) setLoading(false);
      });
    return () => {
      active = false;
    };
    // load 는 아래 의존성으로만 달라진다.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [org.id, locale, t, view]);
  async function refresh() {
    // 같은 키의 모든 인증서 상태가 바뀌므로 서버에서 목록을 다시 조회한다.
    setCerts([]);
    setRoots([]);
    setRequests([]);
    const status = await load();
    if (status !== null) setError(signingError(status, t, locale));
  }
  async function mutate(request: () => Promise<{ response: Response }>) {
    if (!owner || pending) return;
    setPending(true);
    setError("");
    try {
      const { response } = await request();
      if (response.ok) await refresh();
      else setError(signingError(response.status, t, locale));
    } catch {
      setCerts([]);
      setRoots([]);
    setRequests([]);
      setError(t.errors.server);
    } finally {
      setPending(false);
    }
  }
  async function create(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const form = e.currentTarget,
      fields = new FormData(form);
    const pem = String(fields.get("pem") ?? "");
    form.reset();
    const client = createManagementClient(locale);
    await mutate(() =>
      view === "certificates"
        ? client.POST(fields.has("request") ? "/api/orgs/{id}/signing/certificate-requests" : "/api/orgs/{id}/signing/certificates", {
            params: { path: { id: org.id } },
            body: { pem, kind: fields.get("kind") as Certificate["kind"] },
          })
        : client.POST("/api/orgs/{id}/signing/trust-roots", {
            params: { path: { id: org.id } },
            body: { pem, name: String(fields.get("name") ?? "") },
          }),
    );
  }
  return (
    <>
      {error && (
        <p role="alert" className="text-error">
          {error}
        </p>
      )}
      {loading && <p role="status">{t.loading}</p>}
      {!loading && !error && view === "overview" && (
        <>
          <div className="grid gap-4 sm:grid-cols-2">
            <Card>
              <Link href={`/${locale}/dashboard/signing/certificates?org=${encodeURIComponent(org.id)}`}>
                {t.certificates}: {certs.length}
              </Link>
              <div className="mt-3 flex flex-wrap gap-2">
                {(["active", "revoked", "blocked"] as const).map((s) => (
                  <Badge key={s} status={statusColor[s]}>
                    {t.statuses[s]}: {certs.filter((c) => c.status === s).length}
                  </Badge>
                ))}
              </div>
            </Card>
            <Card>
              <Link href={`/${locale}/dashboard/signing/trust-roots?org=${encodeURIComponent(org.id)}`}>
                {t.trustRoots}: {roots.length}
              </Link>
            </Card>
            {(["expired", "expiringSoon"] as const).map((d) => (
              <Card key={d}>
                <Badge status={d === "expired" ? "error" : "warning"}>
                  {t[d]}: {certs.filter((c) => c.decision === d).length}
                </Badge>
                {certs
                  .filter((c) => c.decision === d)
                  .map((c) => (
                    <p key={c.id} className="mt-2 break-all text-sm">
                      {c.subject} · {c.notAfter}
                    </p>
                  ))}
              </Card>
            ))}
          </div>
          <PackagePolicy org={org} locale={locale} t={t} certs={certs} />
          <ReleaseLifecycle orgID={org.id} owner={owner} locale={locale} labels={t} />
        </>
      )}
      {!loading && !error && view === "certificates" && (
        <section className="space-y-4" aria-label={t.certificates}>
          {certs.length === 0 && <p>{t.empty}</p>}
          {certs.map((c) => (
            <Card key={c.id} className="space-y-3">
              <h2 className="font-bold text-ink"><Link href={`/${locale}/dashboard/signing/certificates/${encodeURIComponent(c.id)}?org=${encodeURIComponent(org.id)}`}>{c.subject}</Link></h2>
              <p className="break-all font-mono text-xs text-ink-2">
                {t.fingerprint}: {c.fingerprint}
              </p>
              <Badge status={statusColor[c.status]}>{t.statuses[c.status]}</Badge>{" "}
              <Badge status={severityColor[c.diagnostic.severity]}>{t.decisions[c.decision]}</Badge>
              <p className="text-sm text-ink-2">
                {t.issuer}: {c.issuer} · {t.validity}: {c.notBefore} → {c.notAfter}
              </p>
              <details>
                <summary className="cursor-pointer text-sm text-accent-ink">{t.detail}</summary>
                <dl className="mt-3 space-y-2 break-all text-sm text-ink-2">
                  <dt>{t.publicKeyFingerprint}</dt>
                  <dd className="font-mono">{c.publicKeyFingerprint}</dd>
                  <dt>{t.kind}</dt>
                  <dd>{t[c.kind]}</dd>
                  <dt>{t.decision}</dt>
                  <dd>
                    {c.diagnostic.severity} · {c.diagnostic.title}
                  </dd>
                </dl>
              </details>
              <div className="flex flex-wrap gap-2">
                {(["active", "revoked", "blocked"] as const).map((status) => (
                  <Button
                    key={status}
                    variant="secondary"
                    disabled={!owner || pending || status === c.status}
                    aria-label={`${t.statuses[status]}: ${c.subject} (${c.fingerprint.slice(0, 12)})`}
                    onClick={() =>
                      mutate(() =>
                        createManagementClient(locale).PATCH("/api/orgs/{id}/signing/certificates/{certificateId}", {
                          params: { path: { id: org.id, certificateId: c.id } },
                          body: { status },
                        }),
                      )
                    }
                  >
                    {t.statuses[status]}
                  </Button>
                ))}
              </div>
            </Card>
          ))}
        </section>
      )}
      {!loading && !error && owner && view === "certificates" && <CertificateIssuance orgID={org.id} locale={locale} t={t} refresh={refresh} />}
      {!loading && !error && owner && view === "certificates" && (
        <section className="space-y-4" aria-label={t.requests}>
          <h2 className="font-bold text-ink">{t.requests}</h2>
          {requests.length === 0 && <p>{t.empty}</p>}
          {requests.map((q) => (
            <Card key={q.id} className="space-y-3">
              <p className="break-all font-mono text-xs">{q.fingerprint}</p>
              <p className="break-all font-mono text-xs text-ink-2">{t.publicKeyFingerprint}: {q.publicKeyFingerprint}</p>
              <Badge status={q.status === "pending" ? "warning" : q.status === "approved" ? "success" : "error"}>{t.requestStates[q.status]}</Badge>
              <p className="text-sm text-ink-2">{t.statuses[q.certificateStatus]} · {q.createdAt}{q.decidedAt ? ` → ${q.decidedAt}` : ""}</p>
              <div className="flex flex-wrap gap-2">
                {(["approve", "reject"] as const).map((decision) => (
                  <Button key={decision} variant="secondary" disabled={pending || q.status !== "pending"}
                    aria-label={`${t[decision === "approve" ? "approveRequest" : "rejectRequest"]}: ${q.fingerprint}`}
                    onClick={() => mutate(() => createManagementClient(locale).POST("/api/orgs/{id}/signing/certificate-requests/{requestId}/decision", {
                      params: { path: { id: org.id, requestId: q.id } }, body: { decision },
                    }))}>{t[decision === "approve" ? "approveRequest" : "rejectRequest"]}</Button>
                ))}
              </div>
            </Card>
          ))}
        </section>
      )}
      {!loading && !error && view === "trustRoots" && (
        <section className="space-y-4" aria-label={t.trustRoots}>
          {roots.length === 0 && <p>{t.empty}</p>}
          {roots.map((r) => (
            <Card key={r.id}>
              <h2 className="font-bold text-ink">{r.name}</h2>
              <p className="mt-2 break-all font-mono text-xs text-ink-2">{r.fingerprint}</p>
              <p className="mt-2 text-sm text-ink-2">
                {r.subject} · {r.notBefore} → {r.notAfter}
              </p>
              <Button
                variant="secondary"
                disabled={!owner || pending}
                aria-label={`${t.remove}: ${r.name}`}
                onClick={() =>
                  mutate(() =>
                    createManagementClient(locale).DELETE("/api/orgs/{id}/signing/trust-roots/{trustRootId}", {
                      params: { path: { id: org.id, trustRootId: r.id } },
                    }),
                  )
                }
              >
                {t.remove}
              </Button>
            </Card>
          ))}
        </section>
      )}
      {view !== "overview" && (
        <Card>
          <h2 className="mb-4 font-bold text-ink">{t.create}</h2>
          {!owner && <p>{t.ownerOnly}</p>}
          <form onSubmit={create}>
            <fieldset disabled={!owner || pending || loading || !ready} className="space-y-4">
              {view === "trustRoots" ? (
                <label className="block">
                  {t.name}
                  <input name="name" required className={inputClass} />
                </label>
              ) : (
                <label className="block">
                  {t.kind}
                  <Select locale={locale} label={t.kind} name="kind" className={inputClass} disabled={!owner || pending || loading || !ready}
                    options={(["publisherSignature", "registryAttestation"] as const).map(k => ({ value: k, label: t[k] }))} />
                </label>
              )}
              {view === "certificates" && <label className="block">
                <input type="checkbox" name="request" /> {t.request}
                <span className="mt-1 block text-sm text-ink-2">{t.requestHelp}</span>
              </label>}
              <label className="block">
                {t.pem}
                <textarea name="pem" required autoComplete="off" className={`${inputClass} min-h-32 font-mono`} />
              </label>
              <Button type="submit">{t.create}</Button>
            </fieldset>
          </form>
        </Card>
      )}
    </>
  );
}
function PackagePolicy({
  org,
  locale,
  t,
  certs,
}: {
  org: OrgMembership;
  locale: string;
  t: Labels;
  certs: Certificate[];
}) {
  const [target, setTarget] = useState<{ scope: string; name: string } | null>(null),
    [policy, setPolicy] = useState<Policy | null>(null),
    [loaded, setLoaded] = useState(false),
    [pending, setPending] = useState(false),
    [error, setError] = useState(""),
    [saved, setSaved] = useState(false);
  const owner = org.role === "owner";
  async function lookup(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    const fields = new FormData(e.currentTarget);
    const next = { scope: String(fields.get("scope")), name: String(fields.get("name")) };
    setLoaded(false);
    setTarget(null);
    setSaved(false);
    setPending(true);
    setError("");
    try {
      const { data, response } = await createManagementClient(locale).GET(
        "/api/orgs/{id}/packages/{scope}/{name}/signing-policy",
        { params: { path: { id: org.id, ...next } } },
      );
      if (response.ok && data) {
        setTarget(next);
        setPolicy(data.policy);
        setLoaded(true);
      } else setError(signingError(response.status, t, locale));
    } catch {
      setError(t.errors.server);
    } finally {
      setPending(false);
    }
  }
  async function update(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!target || !owner) return;
    const f = new FormData(e.currentTarget);
    await change({
      requireSignature: f.has("required"),
      enforcement: f.get("enforcement") as Policy["enforcement"],
      allowedSigners: f.getAll("signers").map(String),
    });
  }
  async function change(body?: Policy) {
    if (!target || !owner || pending) return;
    setPending(true);
    setError("");
    setSaved(false);
    try {
      const client = createManagementClient(locale),
        params = { path: { id: org.id, ...target } };
      const { data, response } = body
        ? await client.PUT("/api/orgs/{id}/packages/{scope}/{name}/signing-policy", { params, body })
        : await client.DELETE("/api/orgs/{id}/packages/{scope}/{name}/signing-policy", { params });
      if (response.ok) {
        setPolicy(data?.policy ?? null);
        setSaved(true);
      } else {
        setLoaded(false);
        setError(signingError(response.status, t, locale));
      }
    } catch {
      setLoaded(false);
      setError(t.errors.server);
    } finally {
      setPending(false);
    }
  }
  return (
    <Card className="space-y-4">
      <h2 className="font-bold text-ink">{t.policy}</h2>
      <form onSubmit={lookup} className="space-y-3">
        <fieldset disabled={pending} className="space-y-3">
          <label className="block">
            {t.scope}
            <input name="scope" required className={inputClass} />
          </label>
          <label className="block">
            {t.package}
            <input name="name" required className={inputClass} />
          </label>
          <Button type="submit">{t.load}</Button>
        </fieldset>
      </form>
      {error && (
        <p role="alert" className="text-error">
          {error}
        </p>
      )}
      {saved && (
        <p role="status" className="text-success">
          {t.saved}
        </p>
      )}
      {loaded && target && (
        <>
          <h3>
            {target.scope}.{target.name}
          </h3>
          {!policy && <p>{t.noPolicy}</p>}
          {!owner && <p>{t.ownerOnly}</p>}
          {/* 저장 뒤에 값을 다시 고치면 «저장됨»은 더 이상 사실이 아니다. */}
          <form
            key={`${target.scope}/${target.name}/${JSON.stringify(policy)}`}
            onSubmit={update}
            onChange={() => setSaved(false)}
          >
            <fieldset disabled={!owner || pending} className="space-y-4">
              <label className="block">
                <input type="checkbox" name="required" defaultChecked={policy?.requireSignature ?? false} />{" "}
                {t.requireSignature}
              </label>
              <label className="block">
                {t.enforcement}
                <Select locale={locale} label={t.enforcement} name="enforcement" defaultValue={policy?.enforcement ?? "warn"} className={inputClass}
                  disabled={!owner || pending} onValueChange={() => setSaved(false)}
                  options={[{ value: "warn", label: t.warn }, { value: "reject", label: t.reject }]} />
              </label>
              <fieldset>
                <legend>{t.allowedSigners}</legend>
                <p className="text-sm text-ink-3">{t.unrestricted}</p>
                {Array.from(new Map(certs.map((c) => [c.publicKeyFingerprint, c])).values()).map((c) => (
                  <label key={c.publicKeyFingerprint} className="mt-2 block break-all text-sm">
                    <input
                      type="checkbox"
                      name="signers"
                      value={c.publicKeyFingerprint}
                      defaultChecked={policy?.allowedSigners.includes(c.publicKeyFingerprint)}
                    />{" "}
                    {c.subject} · {c.publicKeyFingerprint}
                  </label>
                ))}
                {policy?.allowedSigners
                  .filter((s) => !certs.some((c) => c.publicKeyFingerprint === s))
                  .map((s) => (
                    <label key={s} className="block break-all">
                      <input type="checkbox" name="signers" value={s} defaultChecked /> {s}
                    </label>
                  ))}
              </fieldset>
              <Button type="submit">{t.save}</Button>{" "}
              <Button variant="secondary" disabled={!policy} onClick={() => change()}>
                {t.remove}
              </Button>
            </fieldset>
          </form>
          <form
            action={`/${locale}/dashboard/signing/releases/${encodeURIComponent(org.id)}/${encodeURIComponent(target.scope)}/${encodeURIComponent(target.name)}`}
          >
            <label className="block">
              {t.version}
              <input name="version" required className={inputClass} />
            </label>
            <Button type="submit">{t.release}</Button>
          </form>
        </>
      )}
    </Card>
  );
}
