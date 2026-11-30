"use client";
import { useEffect, useRef, useState, type FormEvent } from "react";
import { createManagementClient } from "@/lib/api/client";
import { getDictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { Card } from "@/components/Card";
import { Badge, type BadgeStatus } from "@/components/Badge";

type DepStatus = components["schemas"]["MirrorReportItem"]["status"];

// #72 DependencyMirrorStatus → 배지 상태. 색만이 아니라 텍스트 라벨로도 상태를 전달한다(WCAG 1.4.1).
const STATUS_BADGE: Record<DepStatus, BadgeStatus> = {
  resolved: "success",
  registry_miss: "error",
  // #72: not_public = 공개 소스 호스트가 아님(GitHub 무접근 OK) = 정상 상태(위반 아님) → 비경보 info.
  not_public: "info",
};

type Report = components["schemas"]["MirrorReport"];

export function MirrorReportPanel({ locale, organizationID }: { locale: string; organizationID: string }) {
  const m = getDictionary(locale).mirrors;
  const [source, setSource] = useState("");
  const [report, setReport] = useState<Report | null>(null);
  const [state, setState] = useState<"idle" | "busy" | "denied" | "failed">("idle");
  const active = useRef<AbortController | null>(null);
  useEffect(() => () => active.current?.abort(), []);
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const dependencies = source.split(/\r?\n/).map(line => line.trim()).filter(Boolean);
    if (!dependencies.length || active.current) return;
    const controller = new AbortController();
    active.current = controller;
    setReport(null); setState("busy");
    try {
      const result = await createManagementClient(locale).POST("/api/orgs/{id}/mirror-report", {
        params: { path: { id: organizationID } }, body: { dependencies }, signal: controller.signal,
      });
      if (controller.signal.aborted) return;
      if (!result.response.ok || !result.data) {
        setState([401, 403, 404].includes(result.response.status) ? "denied" : "failed");
        return;
      }
      const report = result.data;
      if (!Array.isArray(report.dependencies) || !Array.isArray(report.invalidURLs)
          || !report.invalidURLs.every(url => typeof url === "string")
          || !report.dependencies.every(item => item && typeof item.repositoryURL === "string" && Object.hasOwn(STATUS_BADGE, item.status)
            && (item.resolvedScope == null || typeof item.resolvedScope === "string")
            && (item.resolvedName == null || typeof item.resolvedName === "string"))
          || report.violationCount !== report.dependencies.filter(item => item.status === "registry_miss").length
          || report.pass !== (report.violationCount === 0 && report.invalidURLs.length === 0)) {
        setState("failed");
        return;
      }
      setReport(report);
      setState("idle");
    } catch {
      if (!controller.signal.aborted) setState("failed");
    } finally {
      if (active.current === controller) active.current = null;
    }
  }
  return <>
    <form onSubmit={submit} className="mt-8 grid gap-2">
      <label htmlFor="mirror-dependencies" className="text-sm font-semibold text-ink">{m.live.dependencies}</label>
      <textarea id="mirror-dependencies" rows={4} maxLength={32000} required value={source} disabled={state === "busy"}
        onChange={event => { setSource(event.target.value); setReport(null); setState("idle"); }}
        className="rounded-lg border border-line bg-surface p-3 font-mono text-sm text-ink" />
      <button type="submit" disabled={state === "busy" || !source.trim()}
        className="justify-self-start rounded-lg bg-accent px-4 py-2 text-sm font-semibold text-on-accent disabled:opacity-50">
        {state === "busy" ? m.live.working : m.live.run}
      </button>
    </form>
    {state === "denied" || state === "failed" ? <p role="alert" className="mt-3 text-sm text-error">{m.live[state]}</p> : null}
    {report && (
      <section className="mt-8" aria-labelledby="mir-report-h">
        <h2 id="mir-report-h" className="text-sm font-semibold text-ink-2">
          {m.report.heading}
        </h2>

        {/* 종합 PASS/FAIL — 색 + 텍스트 라벨 + 아이콘(색만으로 상태를 전달하지 않는다). */}
        <Card className="mt-3 flex flex-wrap items-center justify-between gap-3">
          <span className="flex items-center gap-2">
            <span
              aria-hidden="true"
              className={report.pass ? "text-success" : "text-error"}
            >
              {report.pass ? "✓" : "✕"}
            </span>
            <span
              className={`text-md font-bold ${report.pass ? "text-success" : "text-error"}`}
            >
              {report.pass ? m.report.pass : m.report.fail}
            </span>
            <span className="text-sm text-ink-2">
              {/* pass=false는 violation(미러 필요) 또는 invalidURL(검증 불가) 둘 다 원인 → count로 구분. */}
              {report.pass
                ? m.report.passSummary
                : report.violationCount > 0
                  ? m.report.failSummary
                  : m.report.failInvalidSummary}
            </span>
          </span>
          <span className="text-sm font-semibold text-ink-2">
            {m.report.violations.replace("{count}", String(report.violationCount))}
          </span>
        </Card>

        {/* 검사 범위를 정직하게 명시한다(원격 소스 컨트롤 의존 + 공개 소스 호스트만). */}
        <p className="mt-3 text-xs text-ink-3">{m.report.scopeNote}</p>

        <ul className="mt-3 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {report.dependencies.map((d, index) => (
            <li
              key={d.repositoryURL + ":" + index}
              className="flex items-center justify-between gap-3 px-5 py-3"
            >
              <span className="min-w-0 truncate font-mono text-xs text-ink">
                {d.repositoryURL}
                {d.resolvedScope ? (
                  <span className="text-ink-3">
                    {" → "}
                    {d.resolvedScope}.{d.resolvedName}
                  </span>
                ) : null}
              </span>
              <Badge status={STATUS_BADGE[d.status]} className="shrink-0">
                {m.report.status[d.status]}
              </Badge>
            </li>
          ))}
        </ul>

        {report.invalidURLs.length > 0 ? (
          <div className="mt-4">
            <h3 className="text-sm font-semibold text-ink-2">
              {m.report.invalidHeading}
            </h3>
            <p className="mt-1 text-xs text-ink-3">{m.report.invalidNote}</p>
            <ul className="mt-2 flex flex-col gap-1">
              {report.invalidURLs.map((u, index) => (
                <li key={u + ":" + index} className="break-all font-mono text-xs text-error">
                  {u}
                </li>
              ))}
            </ul>
          </div>
        ) : null}
      </section>

    )}
  </>;
}
