"use client";

import { Logo } from "./Logo";
import { SSOLogin } from "./SSOLogin";
import { useCallback, useEffect, useRef, useState } from "react";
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
  passkeyError?: string;
  otherMethods?: string;
  pending?: string;
  or?: string;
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
  const [error, setError] = useState<"invalid" | "server" | "passkey" | null>(null);
  const [pending, setPending] = useState(false);
  const [ready, setReady] = useState(false);
  const generation = useRef(0);
  const onAuthPending = useCallback((value: boolean) => {
    if (value) { setSocialState(null); setError(null); }
    setPending(value);
  }, []);
  useEffect(() => {
    generation.current++; setReady(true);
    return () => { generation.current++; };
  }, []);

  function dismissSocialNotice() {
    setSocialState(null);
    const query = new URLSearchParams(location.search);
    if (!query.has("social")) return;
    query.delete("social");
    const search = query.toString();
    history.replaceState(history.state, "", location.pathname + (search ? "?" + search : "") + location.hash);
  }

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
    onAuthPending(true);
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

  const otherMethods = labels.otherMethods ?? labels.social?.otherMethods;
  const methodSeparator = labels.or ?? labels.social?.or;
  let authHost = "";
  try {
    const origin = legacyRecovery ? process.env.NEXT_PUBLIC_LEGACY_APP_ORIGIN : process.env.NEXT_PUBLIC_APP_BASE_URL;
    const url = new URL(origin ?? "");
    if (url.protocol === "https:" || url.protocol === "http:") authHost = url.host;
  } catch { /* The caption does not supply or relax the authentication origin. */ }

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
      {!secondFactor && <><Field id="email" label={labels.email} type="email" required autoComplete="email" placeholder="you@company.com" />
      <Field
        id="password"
        label={labels.password}
        type="password"
        required
        autoComplete={mode === "login" ? "current-password" : "new-password"}
        placeholder={mode === "login" ? "••••••••" : undefined}
      /></>}
      {secondFactor && <>
        <Field id="code" label={useRecovery ? labels.recoveryCode ?? "Recovery code" : labels.totpCode ?? "Authentication code"} type="text" autoComplete={useRecovery ? "off" : "one-time-code"} autoCapitalize="none" autoCorrect="off" spellCheck={false} autoFocus required inputMode={useRecovery ? "text" : "numeric"} pattern={useRecovery ? undefined : "[0-9]{6}"} placeholder={useRecovery ? undefined : "123456"} />
        <label className="flex min-h-11 items-center gap-2.5 text-sm text-ink"><input type="checkbox" className="h-[18px] w-[18px] accent-accent" checked={useRecovery} onChange={event => setUseRecovery(event.target.checked)} />{labels.recoveryCode}</label>
      </>}
      {error ? (
        <p role="alert" className="text-sm text-error">
          {error === "passkey" ? labels.passkeyError ?? labels.serverError : error === "invalid" ? secondFactor ? labels.social?.mfaError ?? labels.error : labels.error : labels.serverError}
        </p>
      ) : null}
      <Button type="submit" disabled={!ready || pending} className={`${secondFactor ? "" : "mt-1 "}h-12 w-full rounded-[10px] text-[15px]`}>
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
      <main className="sr-login-page mx-auto w-full max-w-[420px] px-6 pb-20 pt-16">
        <div className="mb-6 flex justify-center"><Logo iconOnly size={52} /></div>
        <h1 className="text-center text-[28px] font-extrabold leading-[1.2] tracking-[-0.035em] text-ink">
          {labels.title}
        </h1>
        {authHost && <p className="mt-4 break-all text-center font-mono text-2xs leading-[18px] text-ink-3">{authHost}</p>}
        <Card className={`sr-login-card mt-7 flex flex-col ${secondFactor ? "gap-3.5" : "gap-5"} rounded-2xl ${legacyRecovery ? "p-7" : "p-6 sm:p-7"}`}>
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
          {secondFactor && labels.social && <p role="status" className="text-sm leading-relaxed text-ink-2">
            {labels.social.mfa}
          </p>}
          {!secondFactor && labels.passkey && <Button type="button" variant="secondary" className="sr-login-method h-12 w-full rounded-[10px] text-[15px]" disabled={pending || !ready} onClick={async () => {
            const ticket = generation.current;
            onAuthPending(true);
            try { await loginWithPasskey(locale); if (ticket === generation.current) finishLogin(); }
            catch { if (ticket === generation.current) { setError("passkey"); setPending(false); } }
          }}><svg aria-hidden="true" focusable="false" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round"><circle cx="9" cy="8" r="4" /><path d="M3 20a6 6 0 0 1 9.5-4.9M17 11a3 3 0 1 1 0 6 3 3 0 0 1 0-6zM19 16v5l1.5-1.5M19 19h1.5" /></svg>{labels.passkey}</Button>}
          {!secondFactor && (socialState === "failed" || socialState === "canceled") && labels.social && <div
            role={socialState === "failed" ? "alert" : "status"}
            className={`sr-login-notice flex flex-col gap-2.5 rounded-[10px] px-4 py-3 text-sm leading-relaxed text-ink ${labels.passkey ? "-mt-2" : ""}`}
            style={socialState === "failed" ? { backgroundColor: "color-mix(in srgb, var(--status-error) 12%, transparent)" } : undefined}>
            <p>{labels.social[socialState]}</p>
            {labels.social.retry && <Button type="button" variant="secondary" className="h-11 self-start rounded-[10px]" onClick={() => {
              dismissSocialNotice();
              (document.querySelector<HTMLElement>(".sr-login-method:not(:disabled)") ?? document.getElementById("email"))?.focus();
            }}>{labels.social.retry}</Button>}
          </div>}
          {!secondFactor && !legacyRecovery && labels.social && <SocialLogin locale={locale} labels={labels.social} pending={pending} onPending={onAuthPending} className={labels.passkey ? "-mt-2" : undefined} />}
          {pending && labels.pending && (secondFactor || legacyRecovery || !labels.social) && <p role="status" className="sr-login-notice rounded-[10px] px-4 py-3 text-sm leading-relaxed text-ink">{labels.pending}</p>}
          {!secondFactor && methodSeparator && (labels.passkey || labels.social) && <div className="-my-0.5 flex items-center gap-3 text-2xs text-ink-3"><span aria-hidden="true" className="h-px flex-1 bg-line" /><span>{methodSeparator}</span><span aria-hidden="true" className="h-px flex-1 bg-line" /></div>}
          {form}
          {secondFactor && otherMethods && <Button type="button" variant="secondary" disabled={pending} className="h-11 w-full rounded-[10px]" onClick={() => {
            setSecondFactor(false); setUseRecovery(false); setError(null);
            dismissSocialNotice();
          }}>{otherMethods}</Button>}

          {(!secondFactor || !otherMethods) && labels.forgotPassword && <RecoveryLink locale={locale} kind="passwordReset">{labels.forgotPassword}</RecoveryLink>}
          {!secondFactor && labels.ssoLogin && labels.ssoSlug && <SSOLogin locale={locale} label={labels.ssoLogin} slugLabel={labels.ssoSlug} errorLabel={labels.serverError} disabled={pending} onPending={onAuthPending} />}
          {(!secondFactor || !otherMethods) && altLink}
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
        className="h-11 min-w-0 rounded-[10px] border border-line bg-canvas px-3 text-sm text-ink focus:border-accent focus:outline-2 focus:outline-offset-2 focus:outline-accent"
      />
    </label>
  );
}
