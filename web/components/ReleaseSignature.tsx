"use client";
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
}: {
  locale: string;
  org: string;
  scope: string;
  name: string;
  version: string;
  labels: Dictionary["signingUI"];
}) {
  const [data, setData] = useState<components["schemas"]["ReleaseSignature"] | null>(null),
    [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    createManagementClient(locale)
      .GET("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}/signature", {
        params: { path: { id: org, scope, name, version } },
      })
      .then(({ data, response }) => {
        if (!active) return;
        if (response.ok && data) setData(data);
        else setError(signingError(response.status, t, locale));
      })
      .catch(() => {
        if (active) setError(t.errors.server);
      });
    return () => {
      active = false;
    };
  }, [locale, org, scope, name, version, t]);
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
        </>
      )}
    </div>
  );
}
