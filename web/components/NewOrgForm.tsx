"use client";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { CodeBlock } from "./CodeBlock";
import { Button } from "./Button";
import { Card } from "./Card";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { PROBLEM_TYPE_RESERVED_SCOPE, isProblemType } from "@/lib/api/problem-types";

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
  errConflict: string;
  errReservedScope: string;
  errServer: string;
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

// org slug·scope 공통 문법 — 소문자 alnum 시작, 하이픈 선두·말미·연속 금지(서버 Organization·SE-0292 scope
// 검증과 동일: `^[a-z0-9](-?[a-z0-9])*$`). 길이만 다르다: org slug ≤63, claimScope 시 scope ≤39.
const IDENT_RE = /^[a-z0-9](?:-?[a-z0-9])*$/;

/// 조직 생성 폼(#222) — `POST /api/orgs`를 호출해 계약(CreateOrgRequest)대로 조직을 생성한다.
/// 성공 시 점유한 scope로 발행하는 CLI 명령을 안내한다(패키지는 폼이 아니라 발행으로 생성되므로).
export function NewOrgForm({
  locale,
  labels,
  initialSlug = "",
  onCreated,
}: {
  locale: string;
  labels: NewOrgLabels;
  initialSlug?: string;
  onCreated?: (organization: { id: string; name: string; slug: string }) => void;
}) {
  const router = useRouter();
  const [name, setName] = useState("");
  const [slug, setSlug] = useState(initialSlug);
  const [claim, setClaim] = useState(true);
  const [errors, setErrors] = useState<{ name?: string; slug?: string; form?: string }>({});
  const [pending, setPending] = useState(false);
  const [created, setCreated] = useState<{
    slug: string;
    claimed: boolean;
  } | null>(null);

  async function submit(event: React.FormEvent) {
    event.preventDefault();
    if (pending) return;
    const next: { name?: string; slug?: string } = {};
    if (!name.trim()) next.name = labels.errName;
    // 문법은 org slug·scope 공통(연속·꼬리 하이픈 금지) — 길이만 claimScope 여부로 분기(서버와 일치).
    if (!IDENT_RE.test(slug)) next.slug = labels.errSlug;
    else if (slug.length > (claim ? 39 : 63)) next.slug = labels.errSlugLen;
    setErrors(next);
    if (Object.keys(next).length > 0) return;

    setPending(true);
    try {
      const organization = await unwrap(
        createManagementClient(locale).POST("/api/orgs", {
          body: { name: name.trim(), slug, claimScope: claim },
        }),
      );
      if (onCreated) onCreated(organization);
      else setCreated({ slug, claimed: claim });
    } catch (err) {
      if (err instanceof ApiError && err.status === 401) {
        // 세션이 만료/폐기된 상태로 폼에 머물러 있었던 경우 — "일시적 오류" 안내로 재시도를
        // 유도하면 계속 401만 받는다. 로그인으로 즉시 보낸다(#222 Codex 지적).
        window.location.assign(`/${locale}/login`);
        return;
      }
      // 409(slug/scope 충돌)만 구체적으로 안내하고, 그 외(5xx 등)는 일반 서버 오류로 뭉친다 —
      // 로그인 폼과 동일하게 실제 장애를 사용자 입력 오류로 오인하지 않도록 구분한다(#222 패턴).
      // 🔴 예약 scope 는 **상태 코드가 아니라 RFC 9457 `type` 으로 구별한다.** 상태만 보고
      // "일시적 오류"로 뭉개면 사용자는 **절대 통과할 수 없는 입력을 계속 재시도**하게 된다
      // (#322 리뷰 지적). 그리고 이건 폼 전체가 아니라 **slug 필드**의 문제이므로 거기 붙인다.
      if (err instanceof ApiError && isProblemType(err.body, PROBLEM_TYPE_RESERVED_SCOPE)) {
        setErrors({ slug: labels.errReservedScope });
        return;
      }
      if (onCreated && (!(err instanceof ApiError) || err.status >= 500)) {
        try {
          const organizations = await unwrap(createManagementClient(locale).GET("/api/orgs"));
          const existing = organizations.find((org) => org.slug === slug && org.role === "owner");
          if (existing) { onCreated(existing); return; }
        } catch (reconciliationError) {
          if (reconciliationError instanceof ApiError && reconciliationError.status === 401) {
            window.location.assign(`/${locale}/login`);
            return;
          }
          // Keep the failure visible; do not retry a possibly committed create.
        }
      }
      const message =
        err instanceof ApiError && err.status === 409 ? labels.errConflict : labels.errServer;
      setErrors({ form: message });
    } finally {
      setPending(false);
    }
  }

  /// 성공 화면의 "대시보드로" 링크 — router.refresh()는 현재 라우트(/dashboard/new)만
  /// 재검증하므로, 이동 직후 refresh해야 /dashboard의 캐시된 RSC payload가 새 조직 없이
  /// 재사용되는 걸 막는다(#222 Codex 지적).
  function goToDashboard(event: React.MouseEvent) {
    event.preventDefault();
    router.push(`/${locale}/${labels.backHref}`);
    router.refresh();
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
            onClick={goToDashboard}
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

      {errors.form ? (
        <span role="alert" className="text-xs text-error">
          {errors.form}
        </span>
      ) : null}

      <div className="mt-2 flex gap-3">
        <Button type="submit" disabled={pending}>
          {labels.submit}
        </Button>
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
