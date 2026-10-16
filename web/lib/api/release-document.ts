import { isIP } from "node:net";
import { isLocale } from "@/lib/i18n";
import { boundedResponse, mediaType, readDomainProblem, safeSegment, validMetadata } from "./public-release";

export type ReleaseDocumentResult = { kind: "present" | "notFound" | "gone" | "unavailable" }
  | { kind: "rateLimited"; retryAfter: number | null };

// IP syntax is not trust: the private ingress must replace external forwarding headers.
export async function checkReleaseDocument(scope: string, name: string, version: string, locale: string, clientIP: string | null): Promise<ReleaseDocumentResult> {
  if (![scope, name, version].every(safeSegment)) return { kind: "notFound" };
  if (!isLocale(locale) || !clientIP || clientIP !== clientIP.trim() || clientIP.includes("%") || !isIP(clientIP)) return { kind: "unavailable" };
  const controller = new AbortController();
  const deadline = setTimeout(() => controller.abort(), 10_000);
  try {
    const raw = process.env.API_INTERNAL_URL;
    if (!raw || !/^https?:\/\/[^\s\u0000-\u001f\u007f/?#\\]+\/?$/i.test(raw)) return { kind: "unavailable" };
    const base = new URL(raw);
    if (base.username || base.password || base.port === "0") return { kind: "unavailable" };
    const response = await fetch(new URL(`/${[scope, name, version].map(encodeURIComponent).join("/")}`, base), {
      method: "GET", credentials: "omit", redirect: "error", cache: "no-store", signal: controller.signal,
      headers: { Accept: "application/vnd.swift.registry.v1+json", "Accept-Language": locale, "X-Forwarded-For": clientIP },
    });
    if (response.headers.get("Content-Version") !== "1"
      || mediaType(response) !== (response.status === 200 ? "application/json" : "application/problem+json")) {
      await response.body?.cancel(); return { kind: "unavailable" };
    }
    const body: unknown = await (await boundedResponse(response)).json();
    if (response.status === 200) return { kind: validMetadata(body, `${scope}.${name}`, version) ? "present" : "unavailable" };
    if (response.status === 429) {
      if (!body || typeof body !== "object" || !("status" in body) || body.status !== 429) return { kind: "unavailable" };
      const rawRetry = response.headers.get("Retry-After") ?? "", retry = /^\d+$/.test(rawRetry) ? Number(rawRetry) : NaN;
      return { kind: "rateLimited", retryAfter: Number.isSafeInteger(retry) && retry > 0 ? retry : null };
    }
    return { kind: readDomainProblem(response, body) };
  } catch { return { kind: "unavailable" }; }
  finally { clearTimeout(deadline); }
}
