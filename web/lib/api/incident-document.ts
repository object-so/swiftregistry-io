import { isIP } from "node:net";
import { isLocale, type Locale } from "@/lib/i18n";
import { boundedJSON, parsePublicIncidentFeed, type PublicIncident } from "./public-incidents";

export type IncidentDocumentFailure = { kind: "unavailable" } | { kind: "rateLimited"; retryAfter: number | null };
type DocumentResult = { kind: "present"; incident: PublicIncident } | { kind: "notFound" } | IncidentDocumentFailure;

// The private web ingress must replace forwarding headers; IP syntax alone does not establish trust.
export async function checkIncidentDocument(id: string, locale: Locale, clientIP: string | null): Promise<DocumentResult> {
  if (!id || id.length > 64 || id === "." || id === ".." || /[\s\u0000-\u001f\u007f\\/%?#]/.test(id)) return { kind: "notFound" };
  const feed = await readIncidentHistory(locale, clientIP);
  if (feed.kind !== "found") return feed;
  const incident = feed.value.find(item => item.id === id);
  return incident ? { kind: "present", incident } : { kind: "notFound" };
}

export async function readIncidentHistory(locale: Locale, clientIP: string | null): Promise<
  { kind: "found"; value: PublicIncident[] } | IncidentDocumentFailure
> {
  if (!isLocale(locale) || !clientIP || clientIP !== clientIP.trim() || clientIP.includes("%") || !isIP(clientIP)) return { kind: "unavailable" };
  const controller = new AbortController();
  const deadline = setTimeout(() => controller.abort(), 10_000);
  try {
    const raw = process.env.API_INTERNAL_URL;
    if (!raw || /[\s\u0000-\u001f\u007f\\?#]/.test(raw)) return { kind: "unavailable" };
    const base = new URL(raw);
    if (!["http:", "https:"].includes(base.protocol) || !base.hostname || base.username || base.password || base.pathname !== "/" || base.search || base.hash || base.port === "0") return { kind: "unavailable" };
    const response = await fetch(new URL("/api/status/incidents", base), {
      method: "GET", credentials: "omit", redirect: "error", cache: "no-store", signal: controller.signal,
      headers: { Accept: "application/json", "Accept-Language": locale, "X-Forwarded-For": clientIP },
    });
    if (response.status !== 200) {
      await response.body?.cancel();
      if (response.status === 429) {
        const rawRetry = response.headers.get("Retry-After") ?? "", retry = /^\d+$/.test(rawRetry) ? Number(rawRetry) : NaN;
        return { kind: "rateLimited", retryAfter: Number.isSafeInteger(retry) && retry > 0 ? retry : null };
      }
      return { kind: "unavailable" };
    }
    if (response.headers.get("Content-Version") !== "1" || response.headers.get("Content-Type")?.split(";", 1)[0].trim().toLowerCase() !== "application/json") {
      await response.body?.cancel();return { kind: "unavailable" };
    }
    const incidents = parsePublicIncidentFeed(await boundedJSON(response));
    if (!incidents) return { kind: "unavailable" };
    return { kind: "found", value: incidents };
  } catch { return { kind: "unavailable" }; }
  finally { clearTimeout(deadline); }
}
