import { NextRequest } from "next/server";
import { afterEach, describe, expect, it, vi } from "vitest";

const ORIGINAL_ENV = { ...process.env };

// middleware.ts는 모듈 로드 시점에 process.env를 읽어 상수를 고정하므로, env를 바꾼 뒤
// resetModules + 동적 import로 매 테스트마다 새로 평가해야 한다.
async function loadMiddleware() {
  vi.resetModules();
  const mod = await import("./middleware");
  return mod.middleware;
}

function makeRequest(path: string, host: string, method = "GET") {
  return new NextRequest(`http://${host}${path}`, { headers: { host }, method });
}

const MIGRATION_ENV = {
  NEXT_PUBLIC_APP_BASE_URL: "https://console.fixture.invalid",
  NEXT_PUBLIC_LEGACY_APP_ORIGIN: "https://app.fixture.invalid",
  NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL: "2030-01-01T00:00:00Z",
};

describe("middleware — app 세그먼트 호스트 게이팅", () => {
  it("keeps billing return credentials on the original host only during recovery", async () => {
    Object.assign(process.env, MIGRATION_ENV);
    vi.spyOn(Date, "now").mockReturnValue(Date.parse("2029-12-31T23:59:59Z"));
    const middleware = await loadMiddleware();
    for (const locale of ["ko", "en", "ja"]) {
      for (const outcome of ["success", "fail"]) {
        const path = `/${locale}/billing/checkout/${outcome}?authKey=dummy&customerKey=dummy&state=dummy&org=dummy`;
        for (const method of ["GET", "HEAD"]) {
          expect(middleware(makeRequest(path, "app.fixture.invalid", method)).headers.get("location")).toBeNull();
        }
        vi.mocked(Date.now).mockReturnValue(Date.parse("2030-01-01T00:00:00Z"));
        const expired = middleware(makeRequest(path, "app.fixture.invalid"));
        expect(expired.headers.get("location")).toBe(`https://console.fixture.invalid/${locale}/billing/checkout/fail`);
        expect(expired.headers.get("referrer-policy")).toBe("no-referrer");
        vi.mocked(Date.now).mockReturnValue(Date.parse("2029-12-31T23:59:59Z"));
        const wrongPort = middleware(makeRequest(path, "app.fixture.invalid:444"));
        expect(wrongPort.status).toBe(409);
        expect(wrongPort.headers.get("location")).toBeNull();
        expect(middleware(makeRequest(path, "app.fixture.invalid", "POST")).status).toBe(409);
      }
    }
  });

  afterEach(() => {
    vi.restoreAllMocks();
    process.env = { ...ORIGINAL_ENV };
  });

  it("APP_HOST 미설정 + 단일호스트 opt-in 없음 → 앱 세그먼트를 404로 차단한다(fail-closed)", async () => {
    delete process.env.NEXT_PUBLIC_APP_BASE_URL;
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const res = middleware(makeRequest("/ko/dashboard", "example.com"));
    expect(res.status).toBe(404);
  });

  it("APP_HOST 미설정 + ALLOW_SINGLE_HOST_DEV=true → 앱 세그먼트를 통과시킨다(명시적 로컬 단일호스트)", async () => {
    delete process.env.NEXT_PUBLIC_APP_BASE_URL;
    process.env.ALLOW_SINGLE_HOST_DEV = "true";
    const middleware = await loadMiddleware();
    const res = middleware(makeRequest("/ko/dashboard", "example.com"));
    expect(res.status).not.toBe(404);
  });

  it("APP_HOST 설정 + 다른 호스트에서 요청 → app 호스트로 redirect", async () => {
    process.env.NEXT_PUBLIC_APP_BASE_URL = "https://app.swiftregistry.io";
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const res = middleware(makeRequest("/ko/dashboard", "swiftregistry.io"));
    expect(res.status).toBe(307);
    expect(res.headers.get("location")).toBe(
      "https://app.swiftregistry.io/ko/dashboard",
    );
  });

  it("APP_HOST 설정 + 같은 호스트에서 요청 → 통과(redirect 없음)", async () => {
    process.env.NEXT_PUBLIC_APP_BASE_URL = "https://app.swiftregistry.io";
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const res = middleware(makeRequest("/ko/dashboard", "app.swiftregistry.io"));
    expect(res.status).not.toBe(404);
    expect(res.headers.get("location")).toBeNull();
  });

  it("비-앱 세그먼트(/ko/packages)는 APP_HOST 미설정이어도 항상 통과한다", async () => {
    delete process.env.NEXT_PUBLIC_APP_BASE_URL;
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const res = middleware(makeRequest("/ko/packages", "example.com"));
    expect(res.status).not.toBe(404);
  });

  it.each(["ko", "en", "ja"])("/%s/dashboard/integrations/jfrog는 app 호스트에서만 제공한다", async (locale) => {
    process.env.NEXT_PUBLIC_APP_BASE_URL = "https://app.swiftregistry.io";
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const path = `/${locale}/dashboard/integrations/jfrog`;
    const app = middleware(makeRequest(path, "app.swiftregistry.io"));
    expect(app.headers.get("location")).toBeNull();
    for (const host of ["registry.swiftregistry.io", "swiftregistry.io"]) {
      const response = middleware(makeRequest(path, host));
      expect(response.status).toBe(307);
      expect(response.headers.get("location")).toBe(`https://app.swiftregistry.io${path}`);
    }
  });

  it.each(["ko", "en", "ja"])("/%s/onboarding stays on the app host", async (locale) => {
    process.env.NEXT_PUBLIC_APP_BASE_URL = "https://app.swiftregistry.io";
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    const middleware = await loadMiddleware();
    const path = `/${locale}/onboarding`;
    for (const host of ["registry.swiftregistry.io", "swiftregistry.io"]) {
      const response = middleware(makeRequest(path, host));
      expect(response.status).toBe(307);
      expect(response.headers.get("location")).toBe(`https://app.swiftregistry.io${path}`);
    }
  });

  // #232에서 scopes/audit을 APP_SEGMENTS에 추가하지 않아 호스트 게이팅이 통째로 스킵됐던
  // 회귀(Codex 지적) — 신규 앱 세그먼트가 추가될 때마다 이 목록에 실제로 등록됐는지 확인한다.
  it.each(["dashboard", "scopes", "audit", "tokens", "billing", "onboarding", "team", "settings", "account", "invite", "sso"])(
    "앱 세그먼트 /ko/%s는 APP_HOST 미설정 + opt-in 없음 → 404로 차단한다",
    async (segment) => {
      delete process.env.NEXT_PUBLIC_APP_BASE_URL;
      delete process.env.ALLOW_SINGLE_HOST_DEV;
      const middleware = await loadMiddleware();
      const res = middleware(makeRequest(`/ko/${segment}`, "example.com"));
      expect(res.status).toBe(404);
    },
  );
  it.each(["forgot-password", "reset-password", "verify-email"])("recovery %s stays on the app host and fails closed without configuration", async (segment) => {
    process.env.NEXT_PUBLIC_APP_BASE_URL = "https://app.swiftregistry.io";
    delete process.env.ALLOW_SINGLE_HOST_DEV;
    let middleware = await loadMiddleware();
    for (const locale of ["ko", "en", "ja"]) {
      const path = `/${locale}/${segment}`;
      expect(middleware(makeRequest(path, "app.swiftregistry.io")).headers.get("location")).toBeNull();
      for (const host of ["swiftregistry.io", "registry.swiftregistry.io"]) {
        const response = middleware(makeRequest(path, host));
        expect(response.status).toBe(307);
        expect(response.headers.get("location")).toBe(`https://app.swiftregistry.io${path}`);
      }
    }
    delete process.env.NEXT_PUBLIC_APP_BASE_URL;
    middleware = await loadMiddleware();
    expect(middleware(makeRequest(`/en/${segment}`, "example.com")).status).toBe(404);
  });

  it("keeps only legacy login GET/HEAD local during the explicit recovery window", async () => {
    Object.assign(process.env, MIGRATION_ENV);
    vi.spyOn(Date, "now").mockReturnValue(Date.parse("2029-01-01T00:00:00Z"));
    const middleware = await loadMiddleware();
    for (const locale of ["ko", "en", "ja"]) {
      for (const method of ["GET", "HEAD"]) {
        expect(middleware(makeRequest(`/${locale}/login`, "app.fixture.invalid", method)).headers.get("location")).toBeNull();
      }
      for (const segment of ["dashboard", "account", "signup", "invite", "reset-password", "verify-email"]) {
        const path = `/${locale}/${segment}`;
        expect(middleware(makeRequest(path, "app.fixture.invalid")).headers.get("location")).toBe(`https://console.fixture.invalid${path}`);
      }
    }
  });

  it("retires the legacy login at the deadline while preserving a safe return query", async () => {
    Object.assign(process.env, MIGRATION_ENV);
    vi.spyOn(Date, "now").mockReturnValue(Date.parse(MIGRATION_ENV.NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL));
    const middleware = await loadMiddleware();
    const path = "/ja/login?next=%2Fja%2Faccount";
    const response = middleware(makeRequest(path, "app.fixture.invalid"));
    expect(response.status).toBe(307);
    expect(response.headers.get("location")).toBe(`https://console.fixture.invalid${path}`);
    expect(response.headers.get("set-cookie")).toBeNull();
    expect(middleware(makeRequest("/ja/login", "console.fixture.invalid")).headers.get("location")).toBeNull();
  });

  it("does not redirect a legacy HTML write body to the new host", async () => {
    Object.assign(process.env, MIGRATION_ENV);
    vi.spyOn(Date, "now").mockReturnValue(Date.parse("2029-01-01T00:00:00Z"));
    const middleware = await loadMiddleware();
    const response = middleware(makeRequest("/ko/login", "app.fixture.invalid", "POST"));
    expect(response.status).toBe(409);
    expect(response.headers.get("location")).toBeNull();
  });

  it("gates encoded app segments and rejects a missing Host", async () => {
    Object.assign(process.env, MIGRATION_ENV);
    vi.spyOn(Date, "now").mockReturnValue(Date.parse("2029-01-01T00:00:00Z"));
    const middleware = await loadMiddleware();
    expect(middleware(makeRequest("/ko/%6cogin", "app.fixture.invalid")).headers.get("location")).toBe("https://console.fixture.invalid/ko/%6cogin");
    expect(middleware(new NextRequest("https://console.fixture.invalid/ko/login")).status).toBe(404);
  });
});
