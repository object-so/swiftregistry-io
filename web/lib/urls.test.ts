import { afterEach, describe, expect, it, vi } from "vitest";

// 베이스 URL은 모듈 로드 시점에 읽으므로, env를 바꾼 뒤 모듈을 다시 불러와 검증한다.
async function load(env: Record<string, string | undefined>) {
  vi.resetModules();
  for (const [key, value] of Object.entries(env)) {
    if (value === undefined) vi.stubEnv(key, "");
    else vi.stubEnv(key, value);
  }
  return import("./urls");
}

describe("publicHref", () => {
  afterEach(() => vi.unstubAllEnvs());

  it("공개 베이스 URL을 붙이고 끝 슬래시를 정리한다", async () => {
    const { publicHref } = await load({ NEXT_PUBLIC_PUBLIC_BASE_URL: "https://swiftregistry.io/" });
    expect(publicHref("/ko/contact-sales")).toBe("https://swiftregistry.io/ko/contact-sales");
    expect(publicHref("ko/contact-sales")).toBe("https://swiftregistry.io/ko/contact-sales");
  });

  it("미설정이면 상대경로로 폴백한다(단일 호스트 로컬 개발)", async () => {
    const { publicHref } = await load({ NEXT_PUBLIC_PUBLIC_BASE_URL: undefined });
    expect(publicHref("/ko/contact-sales")).toBe("/ko/contact-sales");
  });
});
