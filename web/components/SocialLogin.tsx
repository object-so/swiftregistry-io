"use client";

import { useEffect, useRef, useState } from "react";
import { accountRequest } from "@/lib/api/account";
import { loginReturnPath } from "@/lib/auth/passkeys";
import { socialAuthorizationURL, socialProviders, type SocialProvider } from "@/lib/auth/social-login";
import { Button } from "./Button";

export interface SocialLoginLabels {
  github: string;
  google: string;
  continueWith: string;
  or: string;
  unavailable: string;
  failed: string;
  canceled: string;
  mfa: string;
  mfaError: string;
  otherMethods: string;
  pending?: string;
  retry?: string;
}

export function SocialLogin({ locale, labels, pending, onPending, className = "" }: {
  locale: string; labels: SocialLoginLabels; pending: boolean; onPending: (value: boolean) => void; className?: string;
}) {
  const [providers, setProviders] = useState<SocialProvider[]>([]);
  const [state, setState] = useState<"loading" | "ready" | "unavailable" | "failed" | "canceled">("loading");
  const operation = useRef<"idle" | "starting" | "navigating">("idle"), generation = useRef(0);
  useEffect(() => {
    generation.current++;
    let active = true;
    void accountRequest<unknown>(locale, "/api/auth/social/providers").then(value => {
      const enabled = socialProviders(value);
      if (active) { setProviders(enabled); setState("ready"); }
    }).catch(() => { if (active) setState("unavailable"); });
    return () => { active = false; generation.current++; };
  }, [locale]);
  useEffect(() => {
    function returned(event: PageTransitionEvent) {
      if (event.persisted && operation.current !== "idle") {
        operation.current = "idle"; generation.current++; onPending(false); setState("canceled");
      }
    }
    window.addEventListener("pageshow", returned);
    return () => window.removeEventListener("pageshow", returned);
  }, [onPending]);

  async function start(provider: SocialProvider) {
    if (pending || operation.current !== "idle") return;
    const ticket = generation.current, origin = location.origin;
    operation.current = "starting";
    onPending(true); setState("ready");
    try {
      const target = loginReturnPath(locale, new URLSearchParams(location.search).get("next"), location.hash);
      const value = await accountRequest<unknown>(locale, `/api/auth/social/${provider}/start`, "POST", {
        locale, returnTo: target === `/${locale}/dashboard` ? undefined : target,
      });
      if (ticket !== generation.current) return;
      const destination = socialAuthorizationURL(provider, value, origin);
      history.replaceState(null, "", location.pathname);
      operation.current = "navigating";
      location.assign(destination);
    } catch {
      if (ticket === generation.current) { operation.current = "idle"; onPending(false); setState("failed"); }
    }
  }

  const standalone = state === "loading" || state === "unavailable" || (state === "ready" && providers.length === 0);
  const pendingNotice = pending && labels.pending ? <p role="status" className={`sr-login-notice rounded-[10px] px-4 py-3 text-sm leading-relaxed text-ink ${standalone ? className : ""}`}>{labels.pending}</p> : null;
  if (state === "unavailable") return pendingNotice ?? <p role="status" className={`text-sm leading-relaxed text-ink-2 ${className}`}>{labels.unavailable}</p>;
  if (standalone) return pendingNotice;
  return <div className={`space-y-4 ${className}`}>
    <div className="space-y-3">
    <div aria-busy={pending} className={`grid gap-2.5 ${providers.length === 1 ? "grid-cols-1" : "grid-cols-2"}`}>
      {providers.map(provider => <Button key={provider} type="button" variant="secondary" className="sr-login-method h-11 w-full rounded-[10px] text-[13.5px]"
        disabled={pending} aria-label={labels.continueWith.replace("{provider}", labels[provider])} onClick={() => void start(provider)}>
        {provider === "github" && <svg aria-hidden="true" focusable="false" width="16" height="16" viewBox="0 0 24 24" fill="currentColor"><path d="M12 .5A11.5 11.5 0 0 0 8.4 22.9c.6.1.8-.3.8-.6v-2c-3.2.7-3.9-1.5-3.9-1.5-.5-1.4-1.3-1.7-1.3-1.7-1-.7.1-.7.1-.7 1.2.1 1.8 1.2 1.8 1.2 1 1.8 2.8 1.3 3.5 1 .1-.8.4-1.3.7-1.6-2.6-.3-5.3-1.3-5.3-5.7 0-1.3.5-2.3 1.2-3.1-.1-.3-.5-1.5.1-3.1 0 0 1-.3 3.3 1.2a11.5 11.5 0 0 1 6 0C18 4.6 19 4.9 19 4.9c.6 1.6.2 2.8.1 3.1.8.8 1.2 1.8 1.2 3.1 0 4.4-2.7 5.4-5.3 5.7.4.4.8 1.1.8 2.2v3.3c0 .3.2.7.8.6A11.5 11.5 0 0 0 12 .5z" /></svg>}{labels[provider]}
      </Button>)}
    </div>
    {pendingNotice}
    {(state === "failed" || state === "canceled") && <p role={state === "failed" ? "alert" : "status"} className="text-sm leading-relaxed text-ink-2">{labels[state]}</p>}
    </div>
  </div>;
}
