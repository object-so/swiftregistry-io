export function operatorWebOrigin(host: string | null, raw = process.env.ADMIN_ORIGIN): URL | null {
  if (!host || !raw) return null;
  try {
    const url = new URL(raw);
    if (url.username || url.password || url.pathname !== "/" || url.search || url.hash) return null;
    const local = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    if (url.protocol !== "https:" && !(process.env.NODE_ENV !== "production" && url.protocol === "http:" && local)) return null;
    for (const other of [process.env.NEXT_PUBLIC_PUBLIC_BASE_URL ?? process.env.NEXT_PUBLIC_SITE_URL ?? "https://swiftregistry.io",
      process.env.NEXT_PUBLIC_SITE_URL, process.env.NEXT_PUBLIC_APP_BASE_URL, process.env.NEXT_PUBLIC_REGISTRY_BASE_URL,
      process.env.NEXT_PUBLIC_LEGACY_APP_ORIGIN ?? process.env.LEGACY_APP_ORIGIN]) {
      if (other && new URL(other).hostname.toLowerCase() === url.hostname.toLowerCase()) return null;
    }
    const supplied = host.toLowerCase();
    const standard = `${url.hostname}:${url.protocol === "https:" ? "443" : "80"}`;
    return supplied === url.host || (!url.port && supplied === standard) ? url : null;
  } catch { return null; }
}
