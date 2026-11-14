"use client";

import { Logo } from "./Logo";
import { SSOLogin } from "./SSOLogin";
import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { accountRequest } from "@/lib/api/account";
import { loginReturnPath, loginWithPasskey } from "@/lib/auth/passkeys";
import { useRouter } from "next/navigation";
import { Button } from "./Button";
import { RecoveryLink } from "./AccountRecovery";
import { Card } from "./Card";
import { CodeBlock } from "./CodeBlock";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { configuredHostMigration, legacyLoginURL } from "@/lib/host-migration";
import { SocialLogin, type SocialLoginLabels } from "./SocialLogin";
import type { SocialLoginState } from "@/lib/auth/social-login";

export interface AuthLabels {
  title: string;
  email: string;
  password: string;
  name?: string;
  submit: string;
  alt: string;
  altHref: string;
  error: string;
  serverError: string;
  forgotPassword?: string;
  totpCode?: string;
  recoveryCode?: string;
  passkey?: string;
  ssoLogin?: string;
  ssoSlug?: string;
  social?: SocialLoginLabels;
  migration?: { title: string; body: string; deadline: string; continue: string };
  // signup 전용(디자인 hero 컬럼) — mode="signup"일 때만 사용.
  blurb?: string;
  noCard?: string;
  terms?: string;
  sentMessage?: string;
  // hero 컬럼의 CodeBlock 복사 버튼 라벨(로케일별) — 없으면 CodeBlock 기본값(한국어)으로
  // 떨어져 en/ja 페이지에 한국어 UI가 섞인다(#235 Codex 지적).
  codeCopy?: string;
  codeCopied?: string;
  codeFailed?: string;
  codeRegion?: string;
}

const TERMINAL = {
  file: "first-resolve.sh",
  code: "$ swift package-registry set https://registry.swiftregistry.io\n$ swift package resolve",
};

/// 로그인/가입 진입 폼(#222 로그인 실연동, #235 signup 실연동+디자인 반영).
///
/// 공급자·복구 기능은 서버 capability가 활성일 때만 표시한다.
export function AuthForm({
  locale,
  mode,
  labels,
  legacyRecovery,
  socialState: initialSocialState,
}: {
  locale: string;
  mode: "login" | "signup";
  labels: AuthLabels;
  legacyRecovery?: { until: string; loginURL: string };
  socialState?: SocialLoginState | null;
}) {
  const router = useRouter();
  const [secondFactor, setSecondFactor] = useState(mode === "login" && initialSocialState === "totp");
  const [socialState, setSocialState] = useState(initialSocialState ?? null);
  const [useRecovery, setUseRecovery] = useState(false);
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<"invalid" | "server" | null>(null);
  const [pending, setPending] = useState(false);
  const [ready, setReady] = useState(false);
  const generation = useRef(0);
  useEffect(() => {
    generation.current++; setReady(true);
    return () => { generation.current++; };
  }, []);

  function primaryLoginURL() {
    return legacyLoginURL(configuredHostMigration(), location.host, locale,
      loginReturnPath(locale, new URLSearchParams(location.search).get("next"), location.hash));
  }

  function finishLogin() {
    const path = loginReturnPath(locale, new URLSearchParams(location.search).get("next"), location.hash);
    const primary = primaryLoginURL();
    history.replaceState(null, "", location.pathname);
    if (primary) { location.assign(primary); return; }
    router.push(path);
    router.refresh();
  }

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);
    setSocialState(null);
    setPending(true);
    const ticket = generation.current;
    const formData = new FormData(event.currentTarget);
    const email = String(formData.get("email") ?? "");
    const password = String(formData.get("password") ?? "");

    if (mode === "signup") {
      const name = String(formData.get("name") ?? "").trim();
      try {
        await unwrap(
          createManagementClient(locale).POST("/api/auth/signup", {
            body: { email, password, name: name || undefined },
          }),
        );
        if (ticket === generation.current) setSent(true);
      } catch (err) {
        // 422(이메일 형식·비밀번호 정책 위반)만 구체 안내, 그 외(5xx 등 실 장애)는 일반 서버 오류로
        // 뭉친다 — 로그인 폼과 동일 패턴(#222 Codex 지적)으로 실 장애를 입력 오류로 오인시키지 않는다.
        if (ticket === generation.current) setError(err instanceof ApiError && err.status === 422 ? "invalid" : "server");
      } finally {
        if (ticket === generation.current) setPending(false);
      }
      return;
    }

    try {
      if (secondFactor) {
        await accountRequest(locale, "/api/auth/login/totp", "POST", useRecovery
          ? { recoveryCode: String(formData.get("code") ?? "") } : { code: String(formData.get("code") ?? "") });
      } else {
        const result: unknown = await unwrap(createManagementClient(locale).POST("/api/auth/login", { body: { email, password } }));
        if (ticket !== generation.current) return;
        if (result && typeof result === "object" && "requiresTOTP" in result && result.requiresTOTP === true) { setSecondFactor(true); setPending(false); return; }
      }
      if (ticket === generation.current) finishLogin();
    } catch (err) {
      if (ticket === generation.current) {
        setError(err instanceof ApiError && err.status === 401 ? "invalid" : "server"); setPending(false);
      }
    }
  }

  const form = sent ? (
    // 폼이 언마운트되며 포커스가 유실되므로 status live region으로 안내를 낭독한다(WCAG 4.1.3).
    <p
      role="status"
      className="rounded-lg border border-line bg-surface px-5 py-4 text-sm leading-relaxed text-ink-2"
    >
      {labels.sentMessage}
    </p>
  ) : (
    <form method="post" onSubmit={onSubmit} className="flex flex-col gap-3.5">
      {mode === "signup" && labels.name ? (
        <Field id="name" label={labels.name} type="text" autoComplete="name" />
      ) : null}
      {!secondFactor && <><Field id="email" label={labels.email} type="email" required autoComplete="email" />
      <Field
        id="password"
        label={labels.password}
        type="password"
        required
        autoComplete={mode === "login" ? "current-password" : "new-password"}
      /></>}
      {secondFactor && <>
        <Field id="code" label={useRecovery ? labels.recoveryCode ?? "Recovery code" : labels.totpCode ?? "Authentication code"} type="text" autoComplete="one-time-code" autoFocus required inputMode={useRecovery ? "text" : "numeric"} pattern={useRecovery ? undefined : "[0-9]{6}"} />
        <label className="flex items-center gap-2 text-sm text-ink-2"><input type="checkbox" checked={useRecovery} onChange={event => setUseRecovery(event.target.checked)} />{labels.recoveryCode}</label>
      </>}
      {error ? (
        <p role="alert" className="text-sm text-error">
          {error === "invalid" ? secondFactor ? labels.social?.mfaError ?? labels.error : labels.error : labels.serverError}
        </p>
      ) : null}
      <Button type="submit" disabled={!ready || pending} className="mt-1 h-12 w-full rounded-[10px] text-[15px]">
        {labels.submit}
      </Button>
      {mode === "signup" && labels.terms ? (
        <p className="text-center text-2xs leading-relaxed text-ink-3">{labels.terms}</p>
      ) : null}
    </form>
  );

  const altLink = (
    <p className="text-center text-sm text-ink-2">
      <Link
        href={`/${locale}/${labels.altHref}`}
        className="font-semibold text-accent-ink hover:underline"
      >
        {labels.alt}
      </Link>
    </p>
  );

  if (mode === "login") {
    return (
      <main className="mx-auto w-full max-w-[420px] px-6 pb-20 pt-16">
        <div className="mb-4 flex justify-center"><Logo iconOnly size={52} /></div>
        <h1 className="text-center text-[28px] font-extrabold tracking-[-0.035em] text-ink">
          {labels.title}
        </h1>
        <Card className={`mt-7 flex flex-col gap-5 rounded-2xl ${legacyRecovery ? "p-7" : "p-6 sm:p-7"}`}>
          {legacyRecovery && labels.migration && <section role="note" aria-labelledby="host-migration-title" className="flex min-w-0 flex-col gap-2 rounded-[10px] border border-line bg-surface p-4 text-sm text-ink-2">
            <h2 id="host-migration-title" className="break-keep text-[15px] font-bold leading-[1.4] text-ink [overflow-wrap:anywhere]">{labels.migration.title}</h2>
            <p className="break-keep leading-[1.7] [overflow-wrap:anywhere]">{labels.migration.body}</p>
            <p className="flex flex-wrap gap-x-2 gap-y-1 text-[13px] leading-[1.7]"><span>{labels.migration.deadline}</span><time className="font-mono text-ink" dateTime={legacyRecovery.until}>{new Date(legacyRecovery.until).toISOString().slice(0, 16).replace("T", " ")} UTC</time></p>
            <a href={legacyRecovery.loginURL} className="self-start text-left font-semibold leading-[normal] text-accent-ink hover:underline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-accent" onClick={event => {
              event.preventDefault();
              const primary = primaryLoginURL() ?? legacyRecovery.loginURL;
              history.replaceState(null, "", location.pathname);
              location.assign(primary);
            }}>{labels.migration.continue}</a>
          </section>}
          {socialState && labels.social && <p role={socialState === "failed" ? "alert" : "status"} className="text-sm leading-relaxed text-ink-2">
            {socialState === "totp" ? labels.social.mfa : labels.social[socialState]}
          </p>}
          {!secondFactor && labels.passkey && <Button type="button" variant="secondary" className="h-12 w-full rounded-[10px]" disabled={pending || !ready} onClick={async () => {
            const ticket = generation.current;
            setPending(true); setError(null);
            try { await loginWithPasskey(locale); if (ticket === generation.current) finishLogin(); }
            catch { if (ticket === generation.current) { setError("invalid"); setPending(false); } }
          }}>{labels.passkey}</Button>}
          {!secondFactor && !legacyRecovery && labels.social && <SocialLogin locale={locale} labels={labels.social} pending={pending} onPending={setPending} className={labels.passkey ? "-mt-2" : undefined} />}
          {form}
          {secondFactor && labels.social && <Button type="button" variant="secondary" disabled={pending} className="h-12 w-full rounded-[10px]" onClick={() => {
            setSecondFactor(false); setUseRecovery(false); setSocialState(null); setError(null);
            const query = new URLSearchParams(location.search); query.delete("social");
            const search = query.toString();
            history.replaceState(null, "", location.pathname + (search ? `?${search}` : "") + location.hash);
          }}>{labels.social.otherMethods}</Button>}

          {labels.forgotPassword && <RecoveryLink locale={locale} kind="passwordReset">{labels.forgotPassword}</RecoveryLink>}
          {!secondFactor && labels.ssoLogin && labels.ssoSlug && <SSOLogin locale={locale} label={labels.ssoLogin} slugLabel={labels.ssoSlug} errorLabel={labels.serverError} disabled={pending} onPending={setPending} />}
          {altLink}
        </Card>
      </main>
    );
  }

  return (
    <main className="mx-auto grid w-full max-w-[1000px] grid-cols-1 items-center gap-14 px-6 pb-20 pt-14 md:grid-cols-2">
      <div className="min-w-0">
        <div className="mb-4"><Logo iconOnly size={52} /></div>
        <h1 className="text-[34px] font-extrabold tracking-[-0.035em] text-ink">{labels.title}</h1>
        {labels.blurb ? (
          <p className="mt-3 text-[15px] leading-relaxed text-ink-2">{labels.blurb}</p>
        ) : null}
        <div className="mt-6">
          <CodeBlock
            language={TERMINAL.file}
            code={TERMINAL.code}
            copyLabel={labels.codeCopy}
            copiedLabel={labels.codeCopied}
            failedLabel={labels.codeFailed}
            regionLabel={labels.codeRegion}
          />
        </div>
        {labels.noCard ? (
          <p className="mt-5 flex items-center gap-2 text-sm text-ink-3">
            <svg
              width="16"
              height="16"
              viewBox="0 0 24 24"
              fill="none"
              stroke="currentColor"
              strokeWidth="2"
              className="text-success"
              aria-hidden="true"
            >
              <path d="M9 12l2 2 4-4" />
              <circle cx="12" cy="12" r="9" />
            </svg>
            {labels.noCard}
          </p>
        ) : null}
      </div>
      <Card className="flex flex-col gap-5 rounded-2xl p-6 sm:p-7">
        {form}
        {altLink}
      </Card>
    </main>
  );
}

function Field({
  id,
  label,
  ...props
}: { id: string; label: string } & React.InputHTMLAttributes<HTMLInputElement>) {
  return (
    <label htmlFor={id} className="flex flex-col gap-2">
      <span className="text-xs font-semibold text-ink-2">{label}</span>
      <input
        id={id}
        name={id}
        {...props}
        className="h-11 min-w-0 rounded-[10px] border border-line bg-canvas px-3 text-sm text-ink focus:border-line-strong focus:outline-none"
      />
    </label>
  );
}
