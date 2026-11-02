"use client";
import { useEffect, useRef, useState } from "react";
import { useRouter } from "next/navigation";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";

export function AcceptInvitation({ locale, labels: t }: { locale: string; labels: { accepting: string; accepted: string; error: string } }) {
  const router = useRouter();
  const started = useRef(false);
  const [state, setState] = useState<"accepting" | "accepted" | "error">("accepting");
  useEffect(() => {
    if (started.current) return;
    started.current = true;
    const token = new URLSearchParams(location.hash.slice(1)).get("token");
    if (!token || token.length > 256) { setState("error"); return; }
    void (async () => {
      try {
        // Check authentication first. Retain only the fragment across the login redirect, never sessionStorage.
        await accountRequest(locale, "/api/auth/me");
        history.replaceState(null, "", location.pathname);
        await accountRequest(locale, "/api/invitations/accept", "POST", { token });
        setState("accepted"); router.refresh();
      } catch (err) {
        if (err instanceof ApiError && err.status === 401) {
          router.replace(`/${locale}/login?next=${encodeURIComponent(`/${locale}/invite`)}#token=${encodeURIComponent(token)}`);
        } else { history.replaceState(null, "", location.pathname); setState("error"); }
      }
    })();
  }, [locale, router]);
  return <p role={state === "error" ? "alert" : "status"} className="mt-5 text-sm text-ink-2">{t[state]}</p>;
}
