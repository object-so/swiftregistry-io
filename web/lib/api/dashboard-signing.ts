import { ApiError, resolveBaseUrl } from "./client";

import type { components } from "./management";

type PackageSchema = components["schemas"]["OrgPackage"];
export type ManagedPackage = PackageSchema & Required<Pick<PackageSchema, "versionCount" | "latestVersion" | "signed">>;
export type PackageDetail = components["schemas"]["ManagedPackageDetail"];
export type CertificateDetail = Required<Pick<components["schemas"]["SigningCertificate"],
  "id" | "subject" | "issuer" | "fingerprint" | "serial" | "notBefore" | "notAfter" | "eku" | "chain" | "status" | "approvalStatus" | "signedReleases"
>>;

/** s5b API는 동일한 관리 호스트·세션·CSRF 경계를 사용한다. */
export async function dashboardRequest<T>(locale: string, path: string, body?: unknown, method = "POST"): Promise<T> {
  const base = resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", process.env.NEXT_PUBLIC_APP_BASE_URL);
  const headers: Record<string, string> = { "Accept-Language": locale };
  if (body !== undefined) {
    const csrf = await fetch(`${base}/api/auth/csrf`, { credentials: "include", cache: "no-store", headers });
    if (!csrf.ok) throw new ApiError(csrf.status, undefined);
    const { token } = await csrf.json();
    if (typeof token !== "string" || !/^[A-Za-z0-9_-]{32,64}\.[a-f0-9]{64}$/.test(token)) throw new ApiError(503, undefined);
    headers["X-CSRF-Token"] = token;
    headers["Content-Type"] = "application/json";
  }
  const response = await fetch(`${base}${path}`, {
    method: body === undefined ? "GET" : method, credentials: "include", cache: "no-store", headers,
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  if (!response.ok) throw new ApiError(response.status, await response.json().catch(() => undefined));
  return response.status === 204 ? undefined as T : await response.json() as T;
}
