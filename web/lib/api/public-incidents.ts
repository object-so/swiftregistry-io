import { isLocale, locales, type Locale } from "@/lib/i18n";

// Public view fields only; Core owns chronology, identifiers and publication approval.
type Localized = Record<Locale, string>;
const severities = ["degraded", "partial-outage", "major-outage"] as const;
const statuses = ["identified", "investigating", "monitoring", "resolved"] as const;
const components = ["package-downloads", "cdn"] as const;
export type PublicIncident = {
  id: string; title: Localized; severity: typeof severities[number]; affected: typeof components[number][];
  startedAt: string; resolvedAt?: string;
  updates: { at: string; status: typeof statuses[number]; text: Localized }[];
  rootCause?: Localized; prevention?: Localized;
};
export type IncidentReadResult<T> = { kind: "found"; value: T } | { kind: "notFound" | "unavailable" | "aborted" }
  | { kind: "rateLimited"; retryAfter: number | null };
const maximumBytes = 4 * 1024 * 1024;
const object = (value: unknown): value is Record<string, unknown> => value !== null && typeof value === "object" && !Array.isArray(value);
const oneOf = <T extends readonly string[]>(value: unknown, values: T): value is T[number] => typeof value === "string" && values.includes(value);
function localized(value: unknown, maximum: number): Localized | null {
  if (!object(value) || !locales.every(locale => typeof value[locale] === "string" && value[locale].trim()
    && value[locale].length <= maximum * 2 && [...value[locale]].length <= maximum)) return null;
  return { ko: value.ko as string, en: value.en as string, ja: value.ja as string };
}
const instant = (value: unknown): value is string => {
  if (typeof value !== "string" || value.length > 64
    || !/^\d{4}-\d{2}-\d{2}[Tt](?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,9})?(?:[Zz]|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/.test(value)
    || !Number.isFinite(Date.parse(value))) return false;
  const day = new Date(value.slice(0, 10) + "T00:00:00Z");
  return Number.isFinite(day.getTime()) && day.toISOString().slice(0, 10) === value.slice(0, 10);
};
function parseIncident(value: unknown): PublicIncident | null {
  if (!object(value) || typeof value.id !== "string" || !/^[a-z0-9][a-z0-9-]{0,63}$/.test(value.id)
    || !oneOf(value.severity, severities) || !Array.isArray(value.affected) || value.affected.length < 1 || value.affected.length > 2
    || !value.affected.every(item => oneOf(item, components)) || new Set(value.affected).size !== value.affected.length
    || !instant(value.startedAt) || (value.resolvedAt !== undefined && !instant(value.resolvedAt))
    || !Array.isArray(value.updates) || value.updates.length < 1 || value.updates.length > 256) return null;
  const title = localized(value.title, 256);
  const rootCause = value.rootCause === undefined ? undefined : localized(value.rootCause, 4096);
  const prevention = value.prevention === undefined ? undefined : localized(value.prevention, 4096);
  if (!title || rootCause === null || prevention === null) return null;
  const updates: PublicIncident["updates"] = [];
  for (const update of value.updates) {
    if (!object(update) || !instant(update.at) || !oneOf(update.status, statuses)) return null;
    const text = localized(update.text, 4096);
    if (!text) return null;
    updates.push({ at: update.at, status: update.status, text });
  }
  return { id: value.id, title, severity: value.severity, affected: value.affected, startedAt: value.startedAt, updates,
    ...(value.resolvedAt !== undefined ? { resolvedAt: value.resolvedAt as string } : {}),
    ...(rootCause !== undefined ? { rootCause } : {}), ...(prevention !== undefined ? { prevention } : {}) };
}
export async function boundedJSON(response: Response): Promise<unknown> {
  const reader = response.body?.getReader();
  if (!reader) throw new Error("Missing public response");
  const chunks: Uint8Array[] = []; let size = 0;
  try {
    while (true) {
      const { done, value } = await reader.read(); if (done) break;
      size += value.byteLength;
      if (size > maximumBytes) { await reader.cancel(); throw new Error("Public response too large"); }
      chunks.push(value);
    }
  } finally { reader.releaseLock(); }
  const bytes = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) { bytes.set(chunk, offset); offset += chunk.byteLength; }
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
}
async function read(path: string, locale: Locale, signal?: AbortSignal): Promise<IncidentReadResult<unknown>> {
  if (typeof window === "undefined" || !isLocale(locale)) return { kind: "unavailable" };
  if (signal?.aborted) return { kind: "aborted" };
  const controller = new AbortController(); const abort = () => controller.abort();
  signal?.addEventListener("abort", abort, { once: true });
  const deadline = setTimeout(abort, 10_000);
  try {
    const raw = process.env.NEXT_PUBLIC_APP_BASE_URL;
    if (!raw || /[\s\u0000-\u001f\u007f\\?#]/.test(raw)) throw new Error("Invalid public API origin");
    const base = new URL(raw);
    if (!["https:", "http:"].includes(base.protocol) || (process.env.NODE_ENV === "production" && base.protocol !== "https:")
      || !base.hostname || base.username || base.password || base.pathname !== "/" || base.search || base.hash || base.port === "0") throw new Error("Invalid public API origin");
    const response = await fetch(new URL(path, base), { method: "GET", credentials: "omit", redirect: "error", cache: "no-store",
      headers: { Accept: "application/json", "Accept-Language": locale }, signal: controller.signal });
    if (response.status !== 200) {
      if (response.status === 404 && response.headers.get("Content-Version") === "1"
        && response.headers.get("Content-Type")?.split(";", 1)[0].trim().toLowerCase() === "application/problem+json") {
        const problem = await boundedJSON(response);
        return object(problem) && problem.status === 404
          && problem.type === "tag:swiftregistry.io,2026-10-16:registry-resource-not-found"
          ? { kind: "notFound" } : { kind: "unavailable" };
      }
      await response.body?.cancel();
      if (response.status === 429) {
        const rawRetry = response.headers.get("Retry-After") ?? ""; const retry = /^\d+$/.test(rawRetry) ? Number(rawRetry) : NaN;
        return { kind: "rateLimited", retryAfter: Number.isSafeInteger(retry) && retry > 0 ? retry : null };
      }
      return { kind: "unavailable" };
    }
    if (response.headers.get("Content-Version") !== "1" || response.headers.get("Content-Type")?.split(";", 1)[0].trim().toLowerCase() !== "application/json") {
      await response.body?.cancel(); return { kind: "unavailable" };
    }
    return { kind: "found", value: await boundedJSON(response) };
  } catch { return { kind: signal?.aborted ? "aborted" : "unavailable" }; }
  finally { clearTimeout(deadline); signal?.removeEventListener("abort", abort); }
}
export async function getPublicIncidents(locale: Locale, signal?: AbortSignal): Promise<IncidentReadResult<PublicIncident[]>> {
  const result = await read("/api/status/incidents", locale, signal);
  if (result.kind !== "found") return result.kind === "notFound" ? { kind: "unavailable" } : result;
  const incidents = parsePublicIncidentFeed(result.value);
  return incidents ? { kind: "found", value: incidents } : { kind: "unavailable" };
}
export async function getPublicIncident(id: string, locale: Locale, signal?: AbortSignal): Promise<IncidentReadResult<PublicIncident>> {
  if (!id || id.length > 64 || id === "." || id === ".." || /[\s\u0000-\u001f\u007f\\/%?#]/.test(id)) return { kind: "notFound" };
  const result = await read(`/api/status/incidents/${encodeURIComponent(id)}`, locale, signal);
  if (result.kind !== "found") return result;
  const incident = parseIncident(result.value);
  return incident && incident.id === id ? { kind: "found", value: incident } : { kind: "unavailable" };
}

export function parsePublicIncidentFeed(value: unknown): PublicIncident[] | null {
  if (!object(value) || !Array.isArray(value.incidents) || value.incidents.length > 256) return null;
  const incidents: PublicIncident[] = []; const ids = new Set<string>();
  for (const item of value.incidents) {
    const incident = parseIncident(item);
    if (!incident || ids.has(incident.id)) return null;
    incidents.push(incident); ids.add(incident.id);
  }
  return incidents;
}
