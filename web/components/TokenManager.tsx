"use client";

import { useState } from "react";
import { CodeBlock } from "./CodeBlock";
import { Button } from "./Button";
import { Card } from "./Card";
import { Badge } from "./Badge";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { useOrganizationDraft } from "./OrganizationDraft";

export interface TokenRow {
  id: string;
  name: string;
  scopes: string[];
  lastUsedAt?: string | null;
  revoked: boolean;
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
}

/// 토큰 관리(#222) — 목록·발급(원본 1회 표시+복사)·폐기를 `POST/GET/DELETE /api/orgs/:orgId/tokens`(#277)로
/// 실연동한다. 원본 토큰은 발급 응답에만 담기고(CreatedToken 계약) 재조회 불가 — 로컬 state에도 별도
/// 보관하지 않고 발급 직후 한 번만 보여준다.
export function TokenManager({
  locale,
  orgId,
  initial,
  labels,
}: {
  locale: string;
  orgId: string;
  initial: TokenRow[];
  labels: TokenLabels;
}) {
  const [tokens, setTokens] = useState<TokenRow[]>(initial);
  const [name, setName] = useState("");
  const [created, setCreated] = useState<{ name: string; secret: string } | null>(
    null,
  );
  const [pending, setPending] = useState(false);
  const [revokingID, setRevokingID] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  useOrganizationDraft(name !== "" || pending || revokingID !== null || created !== null);

  function handleUnauthorized(err: unknown): boolean {
    if (err instanceof ApiError && err.status === 401) {
      // NewOrgForm과 동일 패턴 — 세션 만료 상태로 페이지에 머물러 있었다면 재시도 대신 로그인으로.
      window.location.assign(`/${locale}/login`);
      return true;
    }
    return false;
  }

  async function create(event: React.FormEvent) {
    event.preventDefault();
    const trimmed = name.trim();
    if (!trimmed || pending) return;
    setError(null);
    setPending(true);
    try {
      const data = await unwrap(
        createManagementClient(locale).POST("/api/orgs/{id}/tokens", {
          params: { path: { id: orgId } },
          // scopes를 생략하면 서버가 owner 동등 canonical 전체(org:admin 포함)를 기본 발급한다(#277
          // 콜드스타트 부트스트랩용 설계). 이 폼은 일반적인 API 토큰 발급(CI publish 등)이 목적이라
          // 최소 권한을 명시한다 — org:admin이 조용히 딸려오면 최소 권한 원칙 위반(Codex #285 지적).
          body: { name: trimmed, scopes: ["package:read", "package:publish"] },
        }),
      );
      setTokens((prev) => [
        {
          id: data.id,
          name: data.name,
          scopes: data.scopes,
          lastUsedAt: null,
          revoked: false,
        },
        ...prev,
      ]);
      setCreated({ name: data.name, secret: data.token });
      setName("");
    } catch (err) {
      if (handleUnauthorized(err)) return;
      setError(labels.errServer);
    } finally {
      setPending(false);
    }
  }

  async function revoke(id: string) {
    if (revokingID) return;
    setError(null);
    setRevokingID(id);
    try {
      await unwrap(
        createManagementClient(locale).DELETE("/api/orgs/{id}/tokens/{tokenId}", {
          params: { path: { id: orgId, tokenId: id } },
        }),
      );
      setTokens((prev) =>
        prev.map((t) => (t.id === id ? { ...t, revoked: true } : t)),
      );
    } catch (err) {
      if (handleUnauthorized(err)) return;
      setError(labels.errServer);
    } finally {
      setRevokingID(null);
    }
  }

  return (
    <div className="flex flex-col gap-6">
      <form onSubmit={create} className="flex flex-wrap items-end gap-3">
        <label className="flex flex-col gap-1.5">
          <span className="text-xs font-semibold text-ink-2">
            {labels.nameLabel}
          </span>
          <input
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder={labels.namePlaceholder}
            className="w-64 rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink placeholder:text-ink-3 focus:border-line-strong focus:outline-none"
          />
        </label>
        <Button type="submit" disabled={!name.trim() || pending}>
          {labels.create}
        </Button>
      </form>

      {error ? (
        <p role="alert" className="text-xs text-error">
          {error}
        </p>
      ) : null}

      {created ? (
        <Card className="border-accent/40">
          <p className="text-sm font-semibold text-ink">{created.name}</p>
          <p className="mt-1 text-xs text-warning">{labels.createdOnce}</p>
          <div className="mt-3">
            <CodeBlock
              code={created.secret}
              copyLabel={labels.copy}
              copiedLabel={labels.copied}
              failedLabel={labels.failed}
              regionLabel={labels.region}
            />
          </div>
        </Card>
      ) : null}

      {tokens.length === 0 ? (
        <p className="text-sm text-ink-3">{labels.empty}</p>
      ) : (
        <ul className="divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
          {tokens.map((t) => (
            <li
              key={t.id}
              className="flex flex-wrap items-center justify-between gap-3 px-5 py-4"
            >
              <div className="flex flex-col gap-1">
                <span className="flex items-center gap-2 text-sm font-semibold text-ink">
                  {t.name}
                  {t.revoked ? (
                    <Badge status="neutral">{labels.revoked}</Badge>
                  ) : null}
                </span>
                <span className="text-2xs text-ink-3">
                  {labels.scopes}: {t.scopes.join(", ")} · {labels.lastUsed}:{" "}
                  {t.lastUsedAt
                    ? new Date(t.lastUsedAt).toLocaleDateString(locale, {
                        timeZone: "UTC",
                      })
                    : labels.never}
                </span>
              </div>
              {!t.revoked ? (
                <Button
                  variant="secondary"
                  onClick={() => revoke(t.id)}
                  disabled={revokingID === t.id}
                  aria-label={`${labels.revoke}: ${t.name}`}
                >
                  {labels.revoke}
                </Button>
              ) : null}
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
