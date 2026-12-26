import type { ReleaseMetadata, PublicReleaseListResult } from "./public-release";
import { isIP } from "node:net";
import { isLocale } from "@/lib/i18n";
import { getPublicRelease, boundedResponse, mediaType, readDomainProblem, readRateLimit, safeSegment, validMetadata, readReleaseList } from "./public-release";

export type ReleaseDocumentResult = { kind: "present"; metadata?: ReleaseMetadata; list?: Extract<PublicReleaseListResult, { kind: "found" }> }
  | { kind: "notFound" | "gone" | "unavailable" }
  | { kind: "rateLimited"; retryAfter: number | null };

function internalOrigin(locale: string, clientIP: string | null) {
  if (!isLocale(locale) || !clientIP || clientIP !== clientIP.trim() || clientIP.includes("%") || !isIP(clientIP)) return null;
  const raw = process.env.API_INTERNAL_URL;
  if (!raw || !/^https?:\/\/[^\s\u0000-\u001f\u007f/?#\\]+\/?$/i.test(raw)) return null;
  try {
    const base = new URL(raw);
    return base.username || base.password || base.port === "0" ? null : base;
  } catch { return null; }
}

// Reuse the public registry decoder and deadline. Only the manifest transport changes on the server.
export async function readReleaseForHTML(metadata: ReleaseMetadata, locale: string, clientIP: string | null) {
  const base = internalOrigin(locale, clientIP);
  if (!base || !clientIP) return { kind: "unavailable" } as const;
  const [scope, name] = metadata.id.split(".");
  return getPublicRelease(scope, name, metadata.version, locale, undefined, metadata, request => {
    const target = new URL(base);
    target.pathname = new URL(request.url).pathname;
    return fetch(target, {
      method: "GET", credentials: "omit", cache: "no-store", redirect: "error", signal: request.signal,
      headers: { Accept: "application/vnd.swift.registry.v1+swift", "Accept-Language": locale, "X-Forwarded-For": clientIP },
    });
  });
}

// IP syntax is not trust: the private ingress must replace external forwarding headers.
type DocumentFailure = Exclude<ReleaseDocumentResult, { kind: "present" }>;
async function checkDocument<T>(segments: string[], locale: string, clientIP: string | null,
  validateBody: (body: unknown) => T, query?: URLSearchParams,
  handleError?: (response: Response, body: unknown) => T,
): Promise<T | DocumentFailure> {
  if (!segments.every(safeSegment)) return { kind: "notFound" };
  const base = internalOrigin(locale, clientIP);
  if (!base || !clientIP) return { kind: "unavailable" };
  const controller = new AbortController();
  const deadline = setTimeout(() => controller.abort(), 10_000);
  try {
    const url = new URL(`/${segments.map(encodeURIComponent).join("/")}`, base);
    if (query) url.search = query.toString();
    const response = await fetch(url, {
      method: "GET", credentials: "omit", redirect: "error", cache: "no-store", signal: controller.signal,
      headers: { Accept: "application/vnd.swift.registry.v1+json", "Accept-Language": locale, "X-Forwarded-For": clientIP },
    });
    if (response.headers.get("Content-Version") !== "1"
      || mediaType(response) !== (response.status === 200 ? "application/json" : "application/problem+json")) {
      await response.body?.cancel(); return { kind: "unavailable" };
    }
    const body: unknown = await (await boundedResponse(response)).json();
    if (response.status === 200) return validateBody(body);
    if (handleError) return handleError(response, body);
    if (response.status === 429) return readRateLimit(response, body);
    return { kind: readDomainProblem(response, body) };
  } catch { return { kind: "unavailable" }; }
  finally { clearTimeout(deadline); }
}

export function checkReleaseDocument(scope: string, name: string, version: string, locale: string, clientIP: string | null): Promise<ReleaseDocumentResult> {
  return checkDocument([scope, name, version], locale, clientIP, (body): ReleaseDocumentResult => validMetadata(body, `${scope}.${name}`, version) ? { kind: "present", metadata: body } : { kind: "unavailable" });
}
export async function checkPackageDocument(scope: string, name: string, locale: string, clientIP: string | null): Promise<ReleaseDocumentResult> {
  const result = await checkDocument([scope, name], locale, clientIP, (body): ReleaseDocumentResult => {
    const list = readReleaseList(body, scope, name);
    return list ? { kind: "present", list } : { kind: "unavailable" };
  });
  return result.kind === "gone" ? { kind: "unavailable" } : result;
}

type PublicPackageSummary = { scope: string; name: string; summary?: string; latestVersion?: string };
type PublicSearchResult = { kind: "found"; packages: PublicPackageSummary[]; total: number }
  | { kind: "invalid" | "denied" | "notFound" | "rateLimited" | "unavailable" };

export async function getPublicPackages(query: string, limit: number, offset: number, locale: string, clientIP: string | null): Promise<PublicSearchResult> {
  const params = new URLSearchParams({ limit: String(limit), offset: String(offset) });
  if (query) params.set("q", query);
  const outcome = await checkDocument(query ? ["search"] : ["search", "catalog"], locale, clientIP, (body): PublicSearchResult => {
    if (!body || typeof body !== "object" || Array.isArray(body)) return { kind: "unavailable" };
    const { results, total, offset: responseOffset, limit: responseLimit } = body as Record<string, unknown>;
    if (!Array.isArray(results) || typeof total !== "number" || !Number.isSafeInteger(total) || total < 0
        || responseOffset !== offset || responseLimit !== limit
        || results.length !== Math.min(limit, Math.max(0, total - offset))) return { kind: "unavailable" };
    const ids = new Set<string>();
    const packages = results.map(row => {
      if (!row || typeof row.identity !== "string" || ids.has(row.identity)
          || (row.summary !== undefined && typeof row.summary !== "string")
          || (row.latestVersion !== undefined && (typeof row.latestVersion !== "string" || !safeSegment(row.latestVersion)))) {
        throw new Error("Invalid registry search result");
      }
      const parts = row.identity.split(".");
      if (parts.length !== 2 || !parts.every(safeSegment)) throw new Error("Invalid package identity");
      ids.add(row.identity);
      return { scope: parts[0], name: parts[1], summary: row.summary, latestVersion: row.latestVersion };
    });
    return { kind: "found", packages, total };
  }, params, (response, body): PublicSearchResult => {
    if (response.status === 429) return { kind: readRateLimit(response, body).kind };
    if (response.status === 400 && readDomainProblem(response, body) === "notFound") return { kind: "invalid" };
    if (response.status === 401 || response.status === 403) return { kind: "denied" };
    if (response.status === 404 && readDomainProblem(response, body) === "notFound") return { kind: "notFound" };
    return { kind: "unavailable" };
  });
  return outcome.kind === "found" ? outcome : { kind: outcome.kind === "gone" ? "unavailable" : outcome.kind };
}
