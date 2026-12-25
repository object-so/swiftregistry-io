"use client";

import { useEffect, useRef, useState } from "react";
import { usePathname, useSearchParams } from "next/navigation";
import type { Me } from "@/lib/auth/session";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { Button } from "./Button";

const copy = {
  en: { title: "Session verification", checking: "Checking your session and organization access…", failed: "Your session could not be verified. Retry before continuing.", expired: "Your session has expired. Log in in a new tab, then retry verification to keep your draft.", changed: "Your account or organization access has changed. Reload to continue. Unsaved changes will be lost.", retry: "Retry verification", login: "Log in again", reload: "Reload page" },
  ko: { title: "세션 확인", checking: "로그인 상태와 조직 권한을 확인하고 있습니다…", failed: "로그인 상태를 확인하지 못했습니다. 다시 확인한 후 계속해 주세요.", expired: "로그인이 만료되었습니다. 새 탭에서 로그인한 후 다시 확인하면 작성 중인 내용을 유지할 수 있습니다.", changed: "계정 또는 조직 권한이 변경되었습니다. 계속하려면 페이지를 다시 불러와 주세요. 저장하지 않은 내용은 사라집니다.", retry: "다시 확인", login: "다시 로그인", reload: "페이지 다시 불러오기" },
  ja: { title: "セッションの確認", checking: "ログイン状態と組織の権限を確認しています…", failed: "ログイン状態を確認できませんでした。再確認してから続けてください。", expired: "ログインの有効期限が切れました。新しいタブでログインしてから再確認すると、入力内容を保持できます。", changed: "アカウントまたは組織の権限が変更されました。ページを再読み込みしてください。未保存の内容は失われます。", retry: "再確認", login: "再ログイン", reload: "ページを再読み込み" },
};

export function SessionVerification({ locale, me, organizationID, onVerified, onReload }: {
  locale: string; me: Me; organizationID?: string; onVerified: (value: Me) => void; onReload: () => void;
}) {
  const panel = useRef<HTMLDialogElement>(null);
  const principal = useRef(me.user.id.toLowerCase());
  const [status, setStatus] = useState<"ready" | "checking" | "failed" | "expired" | "changed">("ready");
  const verify = useRef<() => void>(() => {});
  const screen = `${usePathname()}?${useSearchParams()}`;
  const shown = useRef(screen);
  useEffect(() => { shown.current = screen; }, [screen]);
  const text = copy[locale as keyof typeof copy] ?? copy.en;

  useEffect(() => {
    let alive = true;
    let request: AbortController | undefined;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const show = () => {
      const dialog = panel.current;
      if (!dialog) return;
      dialog.removeAttribute("aria-hidden");
      if (!dialog.open) dialog.showModal();
    };
    const check = async () => {
      if (request && !request.signal.aborted) return;
      clearTimeout(timer);
      const controller = new AbortController(); request = controller;
      const requestTimer = setTimeout(() => controller.abort(), 10_000);
      timer = requestTimer;
      show(); setStatus("checking");
      try {
        const fresh = await unwrap(createManagementClient(locale).GET("/api/auth/me", { signal: controller.signal }));
        if (!alive || controller.signal.aborted || request !== controller) return;
        const selected = (value: Me) => value.memberships.find(item => item.organizationID.toLowerCase() === organizationID?.toLowerCase());
        const roster = (value: Me) => value.memberships.map(item => `${item.organizationID.toLowerCase()}:${item.role}`).sort().join("|");
        if (fresh.user.id.toLowerCase() !== principal.current
          || (organizationID ? !selected(fresh) || selected(fresh)?.role !== selected(me)?.role : roster(fresh) !== roster(me))) {
          setStatus("changed"); return;
        }
        onVerified(fresh);
        panel.current?.close(); panel.current?.setAttribute("aria-hidden", "true");
        setStatus("ready");
      } catch (error) {
        if (alive && request === controller) setStatus(error instanceof ApiError && error.status === 401 ? "expired" : "failed");
      } finally {
        clearTimeout(requestTimer);
        if (request === controller) {
          request = undefined;
          if (alive && controller.signal.aborted) setStatus("failed");
        }
      }
    };
    verify.current = () => { void check(); };
    const blur = () => request?.abort();
    const hide = () => { request?.abort(); show(); setStatus("checking"); };
    const visibility = () => { if (document.visibilityState === "visible") void check(); else hide(); };
    const restore = (event: PageTransitionEvent) => { if (event.persisted) { show(); onReload(); } };
    window.addEventListener("focus", verify.current);
    // Back and forward can show a cached screen without asking the server. Links to a hash also fire popstate.
    const history = () => {
      if (shown.current !== `${window.location.pathname}?${new URLSearchParams(window.location.search)}`) void check();
    };
    window.addEventListener("popstate", history);
    window.addEventListener("blur", blur);
    document.addEventListener("visibilitychange", visibility);
    window.addEventListener("pagehide", hide);
    window.addEventListener("pageshow", restore);
    const focus = verify.current;
    // A changed organization cancels the previous check while the dialog is still open.
    if (panel.current?.open) void check();
    return () => {
      alive = false; request?.abort(); clearTimeout(timer);
      window.removeEventListener("focus", focus);
      window.removeEventListener("popstate", history);
      window.removeEventListener("blur", blur);
      document.removeEventListener("visibilitychange", visibility);
      window.removeEventListener("pagehide", hide);
      window.removeEventListener("pageshow", restore);
    };
  }, [locale, me, organizationID, onVerified, onReload]);

  return <dialog ref={panel} aria-label={text.title} aria-hidden={status === "ready" ? "true" : undefined}
    onCancel={event => event.preventDefault()}
    className="fixed inset-0 m-0 h-dvh max-h-none w-screen max-w-none border-0 bg-canvas p-6 text-ink backdrop:bg-canvas">
    <div className="mx-auto flex min-h-full max-w-lg flex-col justify-center gap-5">
      <h2 className="text-xl font-bold">{text.title}</h2>
      <p role="status" className="text-sm leading-relaxed text-ink-2">{status === "ready" ? text.checking : text[status]}</p>
      {status === "changed" ? <Button type="button" onClick={onReload}>{text.reload}</Button>
        : status !== "checking" && status !== "ready" && <>
          {status === "expired" && <a href={`/${locale}/login`} target="_blank" rel="noopener noreferrer" className="text-accent-ink underline">{text.login}</a>}
          <Button type="button" onClick={() => verify.current()}>{text.retry}</Button>
        </>}
    </div>
  </dialog>;
}
