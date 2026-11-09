export interface HostMigration {
  primary: URL;
  legacy: URL;
  until: number;
}

function origin(value: string | undefined, production: boolean): URL | null {
  if (!value || /[\u0000-\u0020\u007f@?#]/.test(value)) return null;
  try {
    const url = new URL(value);
    if (url.username || url.password || url.search || url.hash || url.pathname !== "/" || url.port === "0") return null;
    if (url.protocol !== "https:" && (production || url.protocol !== "http:" || !["localhost", "127.0.0.1", "[::1]"].includes(url.hostname))) return null;
    return url;
  } catch {
    return null;
  }
}

export function parseHostMigration(primaryValue: string | undefined, legacyValue: string | undefined, untilValue: string | undefined, production = true): HostMigration | null {
  const primary = origin(primaryValue, production), legacy = origin(legacyValue, production);
  if (!primary || !legacy || primary.hostname === legacy.hostname || !untilValue) return null;
  const until = Date.parse(untilValue);
  if (!Number.isFinite(until) || new Date(until).toISOString().replace(".000Z", "Z") !== untilValue) return null;
  return { primary, legacy, until };
}

export function configuredHostMigration(): HostMigration | null {
  return parseHostMigration(process.env.NEXT_PUBLIC_APP_BASE_URL, process.env.NEXT_PUBLIC_LEGACY_APP_ORIGIN,
    process.env.NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL, process.env.NODE_ENV !== "development");
}

export function isLegacyHost(config: HostMigration | null, host: string | null): boolean {
  if (!config || !host) return false;
  const authority = host.toLowerCase();
  const standardPort = config.legacy.protocol === "https:" ? "443" : "80";
  return authority === config.legacy.host || (!config.legacy.port && authority === `${config.legacy.hostname}:${standardPort}`);
}

export function usesLegacyHostname(config: HostMigration | null, host: string | null): boolean {
  if (!config || !host) return false;
  const authority = host.toLowerCase();
  return authority === config.legacy.hostname || authority.startsWith(`${config.legacy.hostname}:`);
}

export function isBillingReturnPath(pathname: string): boolean {
  return /^\/(ko|en|ja)\/billing\/checkout\/(success|fail)\/?$/.test(pathname);
}

export function legacyRecoveryPageAllowed(config: HostMigration | null, host: string | null, pathname: string, method: string, now = Date.now()): boolean {
  return Boolean(config && isLegacyHost(config, host) && Number.isFinite(now) && now < config.until
    && ["GET", "HEAD"].includes(method) && (/^\/(ko|en|ja)\/login\/?$/.test(pathname) || isBillingReturnPath(pathname)));
}

export function legacyLoginURL(config: HostMigration | null, host: string | null, locale: string, returnPath: string): string | null {
  if (!config || !isLegacyHost(config, host) || !["ko", "en", "ja"].includes(locale)) return null;
  const target = new URL(`/${locale}/login`, config.primary);
  const prefix = `/${locale}/invite#token=`;
  const token = returnPath.startsWith(prefix) ? returnPath.slice(prefix.length) : "";
  if (/^[A-Za-z0-9_-]{1,256}$/.test(token)) {
    target.searchParams.set("next", `/${locale}/invite`);
    target.hash = `token=${token}`;
  }
  return target.toString();
}
