import type { ReleaseMetadata, PublicReleaseListResult } from "./public-release";
import { isIP } from "node:net";
import { isLocale } from "@/lib/i18n";
import { boundedResponse, mediaType, readDomainProblem, readRateLimit, safeSegment, validMetadata, readReleaseList } from "./public-release";

export type ReleaseDocumentResult = { kind: "present"; metadata?: ReleaseMetadata; list?: Extract<PublicReleaseListResult, { kind: "found" }> }
  | { kind: "notFound" | "gone" | "unavailable" }
  | { kind: "rateLimited"; retryAfter: number | null };

// IP syntax is not trust: the private ingress must replace external forwarding headers.
async function checkDocument(segments: string[], locale: string, clientIP: string | null, validateBody: (body: unknown) => ReleaseDocumentResult): Promise<ReleaseDocumentResult> {
  if (!segments.every(safeSegment)) return { kind: "notFound" };
  if (!isLocale(locale) || !clientIP || clientIP !== clientIP.trim() || clientIP.includes("%") || !isIP(clientIP)) return { kind: "unavailable" };
  const controller = new AbortController();
  const deadline = setTimeout(() => controller.abort(), 10_000);
  try {
    const raw = process.env.API_INTERNAL_URL;
    if (!raw || !/^https?:\/\/[^\s\u0000-\u001f\u007f/?#\\]+\/?$/i.test(raw)) return { kind: "unavailable" };
    const base = new URL(raw);
    if (base.username || base.password || base.port === "0") return { kind: "unavailable" };
    const response = await fetch(new URL(`/${segments.map(encodeURIComponent).join("/")}`, base), {
      method: "GET", credentials: "omit", redirect: "error", cache: "no-store", signal: controller.signal,
      headers: { Accept: "application/vnd.swift.registry.v1+json", "Accept-Language": locale, "X-Forwarded-For": clientIP },
    });
    if (response.headers.get("Content-Version") !== "1"
      || mediaType(response) !== (response.status === 200 ? "application/json" : "application/problem+json")) {
      await response.body?.cancel(); return { kind: "unavailable" };
    }
    const body: unknown = await (await boundedResponse(response)).json();
    if (response.status === 200) return validateBody(body);
    if (response.status === 429) return readRateLimit(response, body);
    return { kind: readDomainProblem(response, body) };
  } catch { return { kind: "unavailable" }; }
  finally { clearTimeout(deadline); }
}

export function checkReleaseDocument(scope: string, name: string, version: string, locale: string, clientIP: string | null): Promise<ReleaseDocumentResult> {
  return checkDocument([scope, name, version], locale, clientIP, body => validMetadata(body, `${scope}.${name}`, version) ? { kind: "present", metadata: body } : { kind: "unavailable" });
}
export async function checkPackageDocument(scope: string, name: string, locale: string, clientIP: string | null): Promise<ReleaseDocumentResult> {
  const result = await checkDocument([scope, name], locale, clientIP, body => {
    const list = readReleaseList(body, scope, name);
    return list ? { kind: "present", list } : { kind: "unavailable" };
  });
  return result.kind === "gone" ? { kind: "unavailable" } : result;
}
