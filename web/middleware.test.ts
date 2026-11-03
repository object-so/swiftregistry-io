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

function makeRequest(path: string, host: string) {
  return new NextRequest(`http://${host}${path}`, { headers: { host } });
}

describe("middleware — app 세그먼트 호스트 게이팅", () => {
  afterEach(() => {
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

});
