"use client";

import { createContext, useContext, useId, useLayoutEffect } from "react";

export const OrganizationDraftContext = createContext<((id: string, active: boolean, warnOnUnload?: boolean) => void) | null>(null);

/** Register unsaved input or a pending operation with the console's organization switch guard. */
export function useOrganizationDraft(active: boolean, warnOnUnload = true) {
  const register = useContext(OrganizationDraftContext);
  const id = useId();
  useLayoutEffect(() => {
    if (register) {
      if (warnOnUnload) register(id, active); else register(id, active, false);
      return () => register(id, false);
    }
    if (!active || !warnOnUnload) return;
    // Onboarding uses these forms outside the console shell.
    const guard = (event: BeforeUnloadEvent) => { event.preventDefault(); event.returnValue = ""; };
    window.addEventListener("beforeunload", guard);
    return () => window.removeEventListener("beforeunload", guard);
  }, [active, id, register, warnOnUnload]);
}
