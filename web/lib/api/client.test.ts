import { describe, expect, it } from "vitest";
import { ApiError, unwrap } from "./client";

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
