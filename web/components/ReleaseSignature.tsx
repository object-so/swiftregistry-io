"use client";
import type { Initial, ReleaseData } from "@/lib/api/initial-signing";
import { useEffect, useState } from "react";
import type { components } from "@/lib/api/management";
import type { Dictionary } from "@/lib/i18n";
import { createManagementClient } from "@/lib/api/client";
import { signingError } from "./SigningManager";
import { Card } from "./Card";
import { Badge } from "./Badge";
export function ReleaseSignature({
  locale,
  org,
  scope,
  name,
  version,
  labels: t,
  initial,
}: {
  initial?: Initial<ReleaseData>;
  locale: string;
  org: string;
  scope: string;
  name: string;
  version: string;
  labels: Dictionary["signingUI"];
}) {
  const seed = initial && "value" in initial ? initial.value : undefined;
  const [data, setData] = useState<components["schemas"]["ReleaseSignature"] | null>(seed?.signature ?? null),
    [error, setError] = useState(initial && "status" in initial ? signingError(initial.status, t, locale) : "");
  const [inventory, setInventory] = useState<components["schemas"]["ReleaseProvenanceInventory"] | null | undefined>(seed?.inventory);
  const proofPath = "/api/orgs/" + [org, "packages", scope, name, "releases", version, "provenance"].map(encodeURIComponent).join("/");
  useEffect(() => {
    if (initial) {
      setData(seed?.signature ?? null); setInventory(seed?.inventory);
      setError("status" in initial ? signingError(initial.status, t, locale) : "");
      return;
    }
    let active = true;
    const client = createManagementClient(locale);
    const params = { path: { id: org, scope, name, version } };
    client.GET("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}/signature", { params })
      .then(({ data, response }) => {
        if (!active) return;
        if (!response.ok || !data) {
          setError(signingError(response.status, t, locale));
          return;
        }
        setData(data);
        return client.GET("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}/provenance", { params })
          .then(({ data, response }) => {
            if (active) setInventory(response.ok && Array.isArray(data?.entries) ? data : null);
          })
          .catch(() => {
            if (active) setInventory(null);
          });
      })
      .catch(() => {
        if (active) setError(t.errors.server);
      });
    return () => {
      active = false;
    };
  }, [locale, org, scope, name, version, t, initial]);
  return (
    <div className="mt-6 space-y-4">
      {error ? (
        <p role="alert" className="text-error">
          {error}
        </p>
      ) : !data ? (
        <p role="status">{t.loading}</p>
      ) : (
        <>
          <Card>
            <h2 className="mb-3 font-bold text-ink">{t.publisherSignature}</h2>
            <Badge status={data.publisherSignature.present ? "success" : "neutral"}>
              {data.publisherSignature.present ? t.present : t.absent}
            </Badge>
            {data.publisherSignature.present && (
              <>
                <p className="mt-2 break-all text-sm text-ink-2">{data.publisherSignature.signerSubject}</p>
                <p className="mt-2 break-all font-mono text-xs text-ink-2">
                  {data.publisherSignature.signerFingerprint}
                </p>
              </>
            )}
          </Card>
          <Card>
            <h2 className="mb-3 font-bold text-ink">{t.registryAttestation}</h2>
            <Badge status="neutral">{t.unavailable}</Badge>
          </Card>
          {inventory && (
            <Card>
              <h2 className="mb-3 font-bold text-ink">{t.releasePublishAuthorization}</h2>
              <p className="text-sm text-ink-2">
                {inventory.publishAuthorization
                  ? t.releasePublishCredential[inventory.publishAuthorization]
                  : t.releasePublishNotRecorded}
              </p>
            </Card>
          )}
          {inventory && (
            <Card>
              <h2 className="mb-3 font-bold text-ink">{t.releasePolicyEvaluation}</h2>
              {inventory.policyEvaluation ? (
                <>
                  <Badge status={inventory.policyEvaluation.decision === "warn" ? "warning" : "neutral"}>
                    {t.releasePolicyDecision[inventory.policyEvaluation.decision]}
                  </Badge>
                  <p className="mt-2 text-sm text-ink-2">
                    <time dateTime={inventory.policyEvaluation.evaluatedAt}>{inventory.policyEvaluation.evaluatedAt}</time>
                  </p>
                </>
              ) : (
                <p className="text-sm text-ink-2">{t.releasePolicyNotRecorded}</p>
              )}
            </Card>
          )}
          {inventory && (
            <Card>
              <h2 className="mb-3 font-bold text-ink">{t.releaseOSVCoverage}</h2>
              <p className="text-sm text-ink-2">
                {t.releaseOSVCoverageStatus[inventory.policyEvaluation?.osvCoverage ?? "notRecorded"]}
              </p>
            </Card>
          )}
          <Card>
            <h2 className="mb-3 font-bold text-ink">{t.releaseEvidence}</h2>
            {inventory === undefined ? (
              <p role="status">{t.loading}</p>
            ) : !inventory ? (
              <p className="text-sm text-ink-2">{t.releaseEvidenceUnavailable}</p>
            ) : inventory.entries.length === 0 ? (
              <p className="text-sm text-ink-2">{t.releaseEvidenceEmpty}</p>
            ) : (
              <ul className="space-y-4">
                {inventory.entries.map(({ provenance, sbom }) => {
                  const href = proofPath + "/" + encodeURIComponent(provenance.documentSHA256);
                  return (
                    <li key={provenance.documentSHA256} className="space-y-2 break-all text-sm text-ink-2">
                      <p>{provenance.builderID}</p>
                      <time dateTime={provenance.verifiedAt}>{provenance.verifiedAt}</time>
                      <div className="flex flex-wrap gap-x-4 gap-y-2">
                        <a className="underline" href={href}>{t.downloadProvenance}</a>
                        {sbom ? <a className="underline" href={href + "/sbom"}>{t.downloadSBOM}</a> : <span>{t.sbomNotLinked}</span>}
                      </div>
                    </li>
                  );
                })}
              </ul>
            )}
          </Card>
        </>
      )}
    </div>
  );
}
