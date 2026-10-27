import { describe, expect, it, vi } from "vitest";
import { ApiError, createManagementClient, resolveBaseUrl, unwrap } from "./client";

describe("management CSRF", () => {
  it("상태 변경 전에 토큰을 받아 헤더로 전달한다", async () => {
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.example.com");
    const token = "n".repeat(32) + "." + "a".repeat(64);
    const seen: (Request | string)[] = [];
    vi.stubGlobal("fetch", vi.fn(async (input: Request | string) => {
      seen.push(input);
      if (typeof input === "string") return Response.json({ token });
      return new Response(null, { status: 204 });
    }));
    try {
      await createManagementClient().POST("/api/auth/logout", {});
      expect(seen[0]).toBe("https://app.example.com/api/auth/csrf");
      expect((seen[1] as Request).headers.get("X-CSRF-Token")).toBe(token);
    } finally { vi.unstubAllGlobals(); vi.unstubAllEnvs(); }
  });

  it("토큰이 없거나 조회가 실패하면 상태 변경 요청을 보내지 않는다", async () => {
    vi.stubEnv("NEXT_PUBLIC_APP_BASE_URL", "https://app.example.com");
    try {
      for (const response of [Response.json({}), new Response(null, { status: 503 })]) {
        const fetcher = vi.fn(async () => response);
        vi.stubGlobal("fetch", fetcher);
        await expect(createManagementClient().POST("/api/auth/logout", {})).rejects.toBeInstanceOf(ApiError);
        expect(fetcher).toHaveBeenCalledTimes(1);
      }
    } finally { vi.unstubAllGlobals(); vi.unstubAllEnvs(); }
  });
});

describe("resolveBaseUrl", () => {
  it("끝 슬래시를 제거한다(이중 슬래시 URL 방지)", () => {
    expect(resolveBaseUrl("X", "https://app.example.com/")).toBe(
      "https://app.example.com",
    );
    expect(resolveBaseUrl("X", "https://app.example.com//")).toBe(
      "https://app.example.com",
    );
  });

  it("브라우저 컨텍스트에서 미설정이면 same-origin(빈 문자열)으로 폴백한다", () => {
    // rewrites(#222)가 /api/*를 프록시하므로 상대 경로가 더 이상 죽은 경로가 아니다 — 단일 호스트
    // 개발(ALLOW_SINGLE_HOST_DEV)에서 로그인이 동작하려면 필요하다.
    expect(resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", undefined)).toBe("");
    expect(resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", "")).toBe("");
  });

  it("서버 컨텍스트(window 없음)에서 미설정이면 죽은 상대 URL 대신 명확한 에러를 던진다", () => {
    // 빈 baseUrl의 상대 경로는 서버 컨텍스트에서 TypeError 크래시 — 조용한 실패 금지.
    const originalWindow = globalThis.window;
    // @ts-expect-error 서버(RSC) 컨텍스트를 시뮬레이션하기 위해 일시적으로 지운다.
    delete globalThis.window;
    try {
      expect(() => resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", undefined)).toThrow(
        /NEXT_PUBLIC_APP_BASE_URL/,
      );
      expect(() => resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", "")).toThrow();
    } finally {
      globalThis.window = originalWindow;
    }
  });
});

describe("unwrap", () => {
  it("성공 응답이면 data를 반환한다", async () => {
    const result = Promise.resolve({
      data: { ok: true },
      response: new Response(null, { status: 200 }),
    });
    await expect(unwrap(result)).resolves.toEqual({ ok: true });
  });

  it("HTTP 오류면 ApiError를 던지고 상태/본문을 보존한다", async () => {
    const result = Promise.resolve({
      error: { title: "거부됨" },
      response: new Response(null, { status: 403 }),
    });
    await expect(unwrap(result)).rejects.toBeInstanceOf(ApiError);
    await unwrap(result).catch((e: unknown) => {
      expect(e).toBeInstanceOf(ApiError);
      if (e instanceof ApiError) {
        expect(e.status).toBe(403);
        expect(e.body).toEqual({ title: "거부됨" });
      }
    });
  });
});
