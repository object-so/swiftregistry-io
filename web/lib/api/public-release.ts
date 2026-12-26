import { createRegistryClient } from "./client";
import type { components } from "./registry";

export type ReleaseMetadata = components["schemas"]["ReleaseMetadata"];
export type PublicReleaseResult = { kind: "notFound" | "gone" | "unavailable" | "aborted" } | {
  kind: "rateLimited"; retryAfter: number | null;
} | {
  kind: "found";
  release: { id: string; version: string; publishedAt: string | null; checksum: string | null;
    archiveURL: string | null; manifest: string | null };
};

// Transport safety only; Core decides whether a scope, name or version is valid.
export const safeSegment = (value: string) => value.length > 0 && value.length <= 256 && value !== "." && value !== ".."
  && !/[\s\u0000-\u001f\u007f\\/%?#]/.test(value);
const asciiFold = (value: string) => value.replace(/[A-Z]/g, letter => letter.toLowerCase());
// RegistryCore.ManifestExtractor.manifestSizeCeiling; bound before JSON/text parsing.
const maximumBytes = 4 * 1024 * 1024;

export async function boundedResponse(response: Response): Promise<Response> {
  const reader = response.body?.getReader();
  if (!reader) return response;
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > maximumBytes) { await reader.cancel(); throw new Error("Invalid registry response"); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return new Response(size ? bytes : null, { status: response.status, statusText: response.statusText, headers: response.headers });
}

export function mediaType(response: Response) {
  return response.headers.get("Content-Type")?.split(";", 1)[0].trim().toLowerCase();
}

export function readDomainProblem(response: Response, body: unknown): "notFound" | "gone" | "unavailable" {
  if (response.headers.get("Content-Version") !== "1" || mediaType(response) !== "application/problem+json"
    || !body || typeof body !== "object" || Array.isArray(body)) return "unavailable";
  const problem = body as { status?: unknown; type?: unknown };
  const types: Record<number, string> = {
    400: "tag:swiftregistry.io,2026-10-16:registry-invalid-request",
    404: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found",
    410: "tag:swiftregistry.io,2026-10-16:registry-release-gone",
  };
  if (problem.status !== response.status || !types[response.status] || problem.type !== types[response.status]) return "unavailable";
  return response.status === 410 ? "gone" : "notFound";
}

export function readRateLimit(response: Response, body: unknown): { kind: "unavailable" } | { kind: "rateLimited"; retryAfter: number | null } {
  if (response.status !== 429 || response.headers.get("Content-Version") !== "1" || mediaType(response) !== "application/problem+json"
    || !body || typeof body !== "object" || !("status" in body) || body.status !== 429) return { kind: "unavailable" };
  const raw = response.headers.get("Retry-After") ?? "", retry = /^\d+$/.test(raw) ? Number(raw) : NaN;
  return { kind: "rateLimited", retryAfter: Number.isSafeInteger(retry) && retry > 0 ? retry : null };
}

export function validMetadata(value: unknown, id: string, version: string): value is ReleaseMetadata {
  if (!value || typeof value !== "object") return false;
  const data = value as Partial<ReleaseMetadata>;
  if (typeof data.id !== "string" || asciiFold(data.id) !== asciiFold(id)
      || data.id.split(".").length !== 2 || !data.id.split(".").every(safeSegment)
      || typeof data.version !== "string" || !safeSegment(data.version)
      // Bind the response to this request's documented spelling without deriving its canonical version.
      || (version !== data.version && version !== `${data.version}.json` && !version.startsWith(`${data.version}+`))
      || !data.metadata || typeof data.metadata !== "object" || Array.isArray(data.metadata)
      || !Array.isArray(data.resources) || data.resources.length > 128) return false;
  if (data.publishedAt !== undefined && (typeof data.publishedAt !== "string"
      || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})$/.test(data.publishedAt)
      || !Number.isFinite(Date.parse(data.publishedAt))
      || new Date(data.publishedAt.slice(0, 10)).toISOString().slice(0, 10) !== data.publishedAt.slice(0, 10))) return false;
  let archives = 0;
  return data.resources.every((resource) => {
    if (!resource || typeof resource !== "object") return false;
    if (resource.name !== "source-archive") return true;
    archives++;
    return archives === 1 && resource.type === "application/zip" && typeof resource.checksum === "string"
      && /^[a-f0-9]{64}$/.test(resource.checksum);
  });
}

function publicClient(locale: string, callerSignal?: AbortSignal) {
  const raw = process.env.NEXT_PUBLIC_REGISTRY_BASE_URL;
  if (!raw || !/^https?:\/\/[^\s\u0000-\u001f\u007f/?#\\]+\/?$/i.test(raw)) throw new Error("Invalid registry origin");
  const base = new URL(raw);
  if (!["http:", "https:"].includes(base.protocol) || base.username || base.password || base.search || base.hash
      || base.pathname !== "/" || (base.port && Number(base.port) < 1)
      || (process.env.NODE_ENV === "production" && base.protocol !== "https:")) throw new Error("Invalid registry origin");
  const client = createRegistryClient(locale);
  const controller = new AbortController();
  const abort = () => controller.abort();
  const deadline = setTimeout(abort, 10_000);
  callerSignal?.addEventListener("abort", abort, { once: true });
  if (callerSignal?.aborted) abort();
  client.use({
    onRequest({ request }) { return new Request(request, { cache: "no-store", redirect: "manual", credentials: "omit", signal: controller.signal }); },
    onResponse({ response }) { return boundedResponse(response); },
  });
  return { base, client, close() { clearTimeout(deadline); callerSignal?.removeEventListener("abort", abort); } };
}

export async function getPublicRelease(scope: string, name: string, version: string, locale: string, signal?: AbortSignal, initialMetadata?: unknown, manifestFetch?: (request: Request) => Promise<Response>): Promise<PublicReleaseResult> {
  if (signal?.aborted) return { kind: "aborted" };
  if (![scope, name, version].every(safeSegment) || !["ko", "en", "ja"].includes(locale)) return { kind: "notFound" };
  let close: (() => void) | undefined;
  try {
    const request = publicClient(locale, signal);
    close = request.close;
    const { base, client } = request;
    let data: ReleaseMetadata;
    if (initialMetadata === undefined) {
      const result = await client.GET("/{scope}/{name}/{version}", { params: { path: { scope, name, version } },
        headers: { Accept: "application/vnd.swift.registry.v1+json" } });
      if (result.response.status === 429) return readRateLimit(result.response, result.error);
      if (result.response.status !== 200) return { kind: readDomainProblem(result.response, result.error) };
      if (result.response.headers.get("Content-Version") !== "1"
          || mediaType(result.response) !== "application/json"
          || !validMetadata(result.data, `${scope}.${name}`, version)) return { kind: "unavailable" };
      data = result.data;
    } else {
      if (!validMetadata(initialMetadata, `${scope}.${name}`, version)) return { kind: "unavailable" };
      data = initialMetadata;
    }
    const [canonicalScope, canonicalName] = data.id.split(".");
    const manifest = await client.GET("/{scope}/{name}/{version}/Package.swift", {
      params: { path: { scope: canonicalScope, name: canonicalName, version: data.version } }, parseAs: "text", ...(manifestFetch ? { fetch: manifestFetch } : {}),
      headers: { Accept: "application/vnd.swift.registry.v1+swift" } });
    if (manifest.response.status === 429) return readRateLimit(manifest.response, manifest.error);
    const missingManifest = manifest.response.status === 404 && readDomainProblem(manifest.response, manifest.error) === "notFound";
    if (!missingManifest && (manifest.response.status !== 200
        || manifest.response.headers.get("Content-Version") !== "1"
        || mediaType(manifest.response) !== "text/x-swift"
        || typeof manifest.data !== "string")) return { kind: "unavailable" };
    const archive = data.resources.find((resource) => resource.name === "source-archive");
    return { kind: "found", release: { id: data.id, version: data.version, publishedAt: data.publishedAt ?? null,
      checksum: archive?.checksum ?? null, archiveURL: archive
        ? `${base.origin}/${[canonicalScope, canonicalName, data.version].map(encodeURIComponent).join("/")}.zip` : null,
      manifest: missingManifest ? null : manifest.data! } };
  } catch { return { kind: signal?.aborted ? "aborted" : "unavailable" }; }
  finally { close?.(); }
}

export type PublicReleaseListResult = { kind: "notFound" | "unavailable" | "aborted" } | {
  kind: "rateLimited"; retryAfter: number | null;
} | {
  kind: "found"; id: string; releases: { version: string; withdrawn: boolean }[];
};

export function readReleaseList(body: unknown, scope: string, name: string): Extract<PublicReleaseListResult, { kind: "found" }> | null {
  if (!body || typeof body !== "object" || Array.isArray(body)) return null;
  const data = body as { releases?: Record<string, { problem?: { status?: unknown } }>; metadata?: { id?: unknown } };
  if (!data.releases || typeof data.releases !== "object" || Array.isArray(data.releases)) return null;
  const releases = [];
  for (const [version, value] of Object.entries(data.releases)) {
    if (!safeSegment(version) || version.includes("+") || !value || typeof value !== "object" || Array.isArray(value)
      || (value.problem !== undefined && (!value.problem || value.problem.status !== 410))) return null;
    releases.push({ version, withdrawn: value.problem !== undefined });
  }
  const canonicalID = data.metadata?.id;
  if (typeof canonicalID !== "string") return null;
  const parts = canonicalID.split(".");
  if (parts.length !== 2 || !parts.every(safeSegment)) return null;
  // Match the registry's case-sensitive representation alias; Core still supplies the identity.
  const requestedName = name.endsWith(".json") ? name.slice(0, -5) : name;
  if (asciiFold(canonicalID) !== asciiFold(`${scope}.${requestedName}`)) return null;
  return { kind: "found", id: canonicalID, releases };
}

export async function getPublicReleaseList(scope: string, name: string, locale: string, signal?: AbortSignal): Promise<PublicReleaseListResult> {
  if (signal?.aborted) return { kind: "aborted" };
  if (![scope, name].every(safeSegment) || !["ko", "en", "ja"].includes(locale)) return { kind: "notFound" };
  let close: (() => void) | undefined;
  try {
    const request = publicClient(locale, signal);
    close = request.close;
    const { client } = request;
    const result = await client.GET("/{scope}/{name}", { params: { path: { scope, name } },
      headers: { Accept: "application/vnd.swift.registry.v1+json" } });
    if (result.response.status === 429) return readRateLimit(result.response, result.error);
    if (result.response.status !== 200) return { kind: readDomainProblem(result.response, result.error) === "notFound" ? "notFound" : "unavailable" };
    if (result.response.headers.get("Content-Version") !== "1"
        || mediaType(result.response) !== "application/json" || !result.data
        || typeof result.data.releases !== "object" || !result.data.releases || Array.isArray(result.data.releases)) return { kind: "unavailable" };
    return readReleaseList(result.data, scope, name) ?? { kind: "unavailable" };
  } catch { return { kind: signal?.aborted ? "aborted" : "unavailable" }; }
  finally { close?.(); }
}
