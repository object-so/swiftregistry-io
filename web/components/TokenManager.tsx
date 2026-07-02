"use client";

import { useState } from "react";
import { CodeBlock } from "./CodeBlock";
import { Button } from "./Button";
import { Card } from "./Card";
import { Badge } from "./Badge";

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
  copy: string;
  copied: string;
  failed: string;
  region: string;
}

/// 토큰 관리 — 목록·발급(원본 1회 표시+복사)·폐기. 실 API 연동 전 mock 상태로 동작하며, 발급 시 원본은
/// 서버가 1회만 반환하는 계약(CreatedToken)을 그대로 흉내 낸다(재조회 불가).
export function TokenManager({
  locale,
  initial,
  labels,
}: {
  locale: string;
  initial: TokenRow[];
  labels: TokenLabels;
}) {
  const [tokens, setTokens] = useState<TokenRow[]>(initial);
  const [name, setName] = useState("");
  const [created, setCreated] = useState<{ name: string; secret: string } | null>(
    null,
  );

  function create(event: React.FormEvent) {
    event.preventDefault();
    const trimmed = name.trim();
    if (!trimmed) return;
    // 원본 토큰은 발급 순간에만 존재 — 클라이언트에서 mock 시크릿을 만들고 목록엔 메타데이터만 남긴다.
    const secret = `swr_${crypto.randomUUID().replace(/-/g, "")}`;
    setTokens((prev) => [
      {
        id: crypto.randomUUID(),
        name: trimmed,
        scopes: ["package:read", "package:publish"],
        lastUsedAt: null,
        revoked: false,
      },
      ...prev,
    ]);
    setCreated({ name: trimmed, secret });
    setName("");
  }

  function revoke(id: string) {
    setTokens((prev) =>
      prev.map((t) => (t.id === id ? { ...t, revoked: true } : t)),
    );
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
        <Button type="submit" disabled={!name.trim()}>
          {labels.create}
        </Button>
      </form>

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
