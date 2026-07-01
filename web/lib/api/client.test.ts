import { describe, expect, it } from "vitest";
import { ApiError, resolveBaseUrl, unwrap } from "./client";

describe("resolveBaseUrl", () => {
  it("끝 슬래시를 제거한다(이중 슬래시 URL 방지)", () => {
    expect(resolveBaseUrl("X", "https://app.example.com/")).toBe(
      "https://app.example.com",
    );
    expect(resolveBaseUrl("X", "https://app.example.com//")).toBe(
      "https://app.example.com",
    );
  });

  it("미설정이면 죽은 상대 URL 대신 명확한 에러를 던진다", () => {
    // 빈 baseUrl의 상대 경로는 서버 컨텍스트에서 TypeError 크래시, 브라우저에선 404 HTML — 조용한 실패 금지.
    expect(() => resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", undefined)).toThrow(
      /NEXT_PUBLIC_APP_BASE_URL/,
    );
    expect(() => resolveBaseUrl("NEXT_PUBLIC_APP_BASE_URL", "")).toThrow();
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
