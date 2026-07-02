"use client";

import { useState } from "react";
import Link from "next/link";
import { CodeBlock } from "./CodeBlock";
import { Button } from "./Button";
import { Card } from "./Card";

export interface NewOrgLabels {
  orgName: string;
  slug: string;
  slugHint: string;
  claimScope: string;
  claimScopeHint: string;
  submit: string;
  cancel: string;
  errName: string;
  errSlug: string;
  errSlugLen: string;
  successTitle: string;
  successBody: string;
  noScopeBody: string;
  publishHint: string;
  copy: string;
  copied: string;
  failed: string;
  region: string;
  backHref: string;
  backLabel: string;
}

// slug: URL-safe 소문자 식별자(하이픈으로 시작 불가, 끝 하이픈 허용).
const SLUG_RE = /^[a-z0-9][a-z0-9-]*$/;
// scope(claimScope 시): SE-0292 문법 — 하이픈은 반드시 영숫자 앞(시작/끝/연속 하이픈 금지), ≤39.
const SCOPE_RE = /^[a-z0-9](?:[a-z0-9]|-(?=[a-z0-9]))*$/;

/// 조직 생성 폼(mock) — 계약(CreateOrgRequest)에 맞춘 클라이언트 검증. 성공 시 점유한 scope로 발행하는
/// CLI 명령을 안내한다(패키지는 폼이 아니라 발행으로 생성되므로).
export function NewOrgForm({
  locale,
  labels,
}: {
  locale: string;
  labels: NewOrgLabels;
}) {
  const [name, setName] = useState("");
  const [slug, setSlug] = useState("");
  const [claim, setClaim] = useState(true);
  const [errors, setErrors] = useState<{ name?: string; slug?: string }>({});
  const [created, setCreated] = useState<{
    slug: string;
    claimed: boolean;
  } | null>(null);

  function submit(event: React.FormEvent) {
    event.preventDefault();
    const next: { name?: string; slug?: string } = {};
    if (!name.trim()) next.name = labels.errName;
    // claimScope면 scope 문법(연속·꼬리 하이픈 금지)까지 강제 — 서버 계약과 일치시켜 무효값이 통과하지 않게.
    if (!(claim ? SCOPE_RE : SLUG_RE).test(slug)) next.slug = labels.errSlug;
    else if (slug.length > (claim ? 39 : 63)) next.slug = labels.errSlugLen;
    setErrors(next);
    if (Object.keys(next).length > 0) return;
    // mock 성공 — 실 API 연동 시 createManagementClient().POST("/api/orgs", …)로 교체.
    setCreated({ slug, claimed: claim });
  }

  if (created) {
    const publishCode = `swift package-registry publish ${created.slug}.MyPackage 1.0.0`;
    return (
      <Card className="border-accent/40">
        <h2 className="text-md font-bold tracking-snug text-ink">
          {labels.successTitle}
        </h2>
        {/* scope를 점유한 경우에만 그 이름으로 발행할 수 있으므로 발행 명령을 안내한다. */}
        {created.claimed ? (
          <>
            <p className="mt-2 text-sm text-ink-2">{labels.successBody}</p>
            <p className="mt-4 text-xs font-semibold text-ink-2">
              {labels.publishHint}
            </p>
            <div className="mt-2">
              <CodeBlock
                code={publishCode}
                language="bash"
                copyLabel={labels.copy}
                copiedLabel={labels.copied}
                failedLabel={labels.failed}
                regionLabel={labels.region}
              />
            </div>
          </>
        ) : (
          <p className="mt-2 text-sm text-ink-2">{labels.noScopeBody}</p>
        )}
        <p className="mt-4 text-sm">
          <Link
            href={`/${locale}/${labels.backHref}`}
            className="font-semibold text-accent-ink hover:underline"
          >
            {labels.backLabel} →
          </Link>
        </p>
      </Card>
    );
  }

  return (
    <form onSubmit={submit} noValidate className="flex max-w-md flex-col gap-4">
      {/* hint·error는 label 밖(aria-describedby로 연결) — label의 접근명이 필드명만 담도록. */}
      <div className="flex flex-col gap-1.5">
        <label htmlFor="orgName" className="text-xs font-semibold text-ink-2">
          {labels.orgName}
        </label>
        <input
          id="orgName"
          value={name}
          onChange={(e) => setName(e.target.value)}
          aria-invalid={errors.name ? true : undefined}
          aria-describedby={errors.name ? "orgName-err" : undefined}
          className="rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink focus:border-line-strong focus:outline-none"
        />
        {errors.name ? (
          <span id="orgName-err" role="alert" className="text-xs text-error">
            {errors.name}
          </span>
        ) : null}
      </div>

      <div className="flex flex-col gap-1.5">
        <label htmlFor="slug" className="text-xs font-semibold text-ink-2">
          {labels.slug}
        </label>
        <input
          id="slug"
          value={slug}
          onChange={(e) => setSlug(e.target.value)}
          aria-invalid={errors.slug ? true : undefined}
          aria-describedby={`slug-hint${errors.slug ? " slug-err" : ""}`}
          className="rounded-lg border border-line bg-surface px-3 py-2 font-mono text-sm text-ink focus:border-line-strong focus:outline-none"
        />
        <span id="slug-hint" className="text-2xs text-ink-3">
          {labels.slugHint}
        </span>
        {errors.slug ? (
          <span id="slug-err" role="alert" className="text-xs text-error">
            {errors.slug}
          </span>
        ) : null}
      </div>

      <label className="flex items-start gap-2">
        <input
          type="checkbox"
          checked={claim}
          onChange={(e) => setClaim(e.target.checked)}
          className="mt-0.5"
        />
        <span className="flex flex-col">
          <span className="text-sm text-ink">{labels.claimScope}</span>
          <span className="text-2xs text-ink-3">{labels.claimScopeHint}</span>
        </span>
      </label>

      <div className="mt-2 flex gap-3">
        <Button type="submit">{labels.submit}</Button>
        <Link
          href={`/${locale}/${labels.backHref}`}
          className="inline-flex items-center rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:text-ink"
        >
          {labels.cancel}
        </Link>
      </div>
    </form>
  );
}
