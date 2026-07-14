"use client";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { Button } from "./Button";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";

export interface AuthLabels {
  title: string;
  email: string;
  password: string;
  name?: string;
  submit: string;
  alt: string;
  altHref: string;
  preview: string;
  sentMessage?: string;
  error?: string;
  serverError?: string;
}

/// 로그인/가입 진입 폼. login은 `POST /api/auth/login`을 호출해 세션 쿠키를 수립하고 대시보드로
/// 이동한다(#222). signup은 아직 mock — API 계약대로 enumeration-safe 안내 메시지만 표시(항상
/// 동일 응답, 계정 존재 여부 미노출) — 실 연동은 후속 스코프.
export function AuthForm({
  locale,
  mode,
  labels,
}: {
  locale: string;
  mode: "login" | "signup";
  labels: AuthLabels;
}) {
  const router = useRouter();
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<"credentials" | "server" | null>(null);
  const [pending, setPending] = useState(false);

  async function onSubmit(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (mode === "signup") {
      setSent(true);
      return;
    }
    setError(null);
    setPending(true);
    const formData = new FormData(event.currentTarget);
    const email = String(formData.get("email") ?? "");
    const password = String(formData.get("password") ?? "");
    try {
      await unwrap(
        createManagementClient(locale).POST("/api/auth/login", {
          body: { email, password },
        }),
      );
      router.push(`/${locale}/dashboard`);
      router.refresh();
    } catch (err) {
      // 401(자격증명 오류)만 "이메일/비밀번호 확인" 메시지로 보여준다. 그 외(503 등 실제 장애)를
      // 같은 메시지로 뭉치면 운영 장애가 사용자 실수처럼 보인다(#222 Codex 지적).
      setError(err instanceof ApiError && err.status === 401 ? "credentials" : "server");
      setPending(false);
    }
  }

  return (
    <main className="mx-auto flex min-h-[70vh] max-w-sm flex-col justify-center px-6 py-16">
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {labels.title}
      </h1>
      {mode === "signup" ? (
        <p className="mt-2 text-xs text-ink-3">{labels.preview}</p>
      ) : null}

      {sent ? (
        // 폼이 언마운트되며 포커스가 유실되므로 status live region으로 안내를 낭독한다(WCAG 4.1.3).
        <p
          role="status"
          className="mt-6 rounded-lg border border-line bg-surface px-5 py-4 text-sm leading-relaxed text-ink-2"
        >
          {labels.sentMessage}
        </p>
      ) : (
        <form onSubmit={onSubmit} className="mt-6 flex flex-col gap-4">
          {mode === "signup" && labels.name ? (
            <Field id="name" label={labels.name} type="text" autoComplete="name" />
          ) : null}
          <Field
            id="email"
            label={labels.email}
            type="email"
            required
            autoComplete="email"
          />
          <Field
            id="password"
            label={labels.password}
            type="password"
            required
            autoComplete={mode === "login" ? "current-password" : "new-password"}
          />
          {error ? (
            <p role="alert" className="text-sm text-red-500">
              {error === "credentials" ? labels.error : labels.serverError ?? labels.error}
            </p>
          ) : null}
          <Button type="submit" disabled={pending} className="mt-2 w-full">
            {labels.submit}
          </Button>
        </form>
      )}

      <p className="mt-6 text-sm text-ink-2">
        <Link
          href={`/${locale}/${labels.altHref}`}
          className="font-semibold text-accent-ink hover:underline"
        >
          {labels.alt}
        </Link>
      </p>
    </main>
  );
}

function Field({
  id,
  label,
  ...props
}: { id: string; label: string } & React.InputHTMLAttributes<HTMLInputElement>) {
  return (
    <label htmlFor={id} className="flex flex-col gap-1.5">
      <span className="text-xs font-semibold text-ink-2">{label}</span>
      <input
        id={id}
        name={id}
        {...props}
        className="rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink focus:border-line-strong focus:outline-none"
      />
    </label>
  );
}
