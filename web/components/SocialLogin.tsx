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

  if (state === "loading" || (state === "ready" && providers.length === 0)) return null;
  if (state === "unavailable") return <p role="status" className={`text-sm leading-relaxed text-ink-2 ${className}`}>{labels.unavailable}</p>;
  return <div className={`space-y-4 ${className}`}>
    <div className={`grid gap-2.5 ${providers.length === 1 ? "grid-cols-1" : "grid-cols-2"}`}>
      {providers.map(provider => <Button key={provider} type="button" variant="secondary" className="h-11 w-full rounded-[10px] text-[15px]"
        disabled={pending} aria-label={labels.continueWith.replace("{provider}", labels[provider])} onClick={() => void start(provider)}>
        {labels[provider]}
      </Button>)}
    </div>
    {(state === "failed" || state === "canceled") && <p role={state === "failed" ? "alert" : "status"} className="text-sm leading-relaxed text-ink-2">{labels[state]}</p>}
    <div className="flex items-center gap-3 text-xs text-ink-3"><span aria-hidden="true" className="h-px flex-1 bg-line" /><span>{labels.or}</span><span aria-hidden="true" className="h-px flex-1 bg-line" /></div>
  </div>;
}
