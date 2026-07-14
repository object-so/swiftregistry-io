import { test, expect } from "@playwright/test";

// #222 — 로그인/로그아웃/세션 가드. mock-api-server.mjs(결정적, 실제 쿠키 왕복)를 거친다.
test.describe("인증 세션", () => {
  test("로그인 실패 시 에러 메시지를 보여주고 대시보드로 이동하지 않는다", async ({ page }) => {
    await page.goto("/ko/login");
    await page.getByLabel("이메일").fill("wrong@example.com");
    await page.getByLabel("비밀번호").fill("wrong-password");
    await page.getByRole("button", { name: "로그인" }).click();
    // getByRole("alert") 단독으로는 Next.js의 route announcer(`#__next-route-announcer__`,
    // 마찬가지로 role=alert)와 매치가 겹쳐 strict mode violation이 날 수 있다(flaky) — 폼 안의
    // alert로 좁힌다.
    await expect(page.locator("form").getByRole("alert")).toBeVisible();
    await expect(page).toHaveURL(/\/ko\/login$/);
  });

  test("세션 쿠키 없이 대시보드에 접근하면 로그인으로 리다이렉트된다", async ({ page }) => {
    await page.goto("/ko/dashboard");
    await expect(page).toHaveURL(/\/ko\/login$/);
  });

  test("로그인 → 로그아웃 → 대시보드 재접근 시 다시 로그인으로 리다이렉트된다", async ({ page }) => {
    await page.goto("/ko/login");
    await page.getByLabel("이메일").fill("dev@example.com");
    await page.getByLabel("비밀번호").fill("hunter2-secret");
    await page.getByRole("button", { name: "로그인" }).click();
    await expect(page).toHaveURL(/\/ko\/dashboard$/);

    // finally 블록은 로그아웃 응답 상태와 무관하게 항상 /login으로 보내므로, URL 확인만으로는
    // 로그아웃 요청 자체가 실패해도(예: 503) 테스트가 통과해버린다 — 응답을 직접 검증한다(#222).
    // 주의: mock-api-server.mjs는 /api/auth/logout에 항상 204만 반환하므로, 이 assertion은
    // 프로덕션에서 관찰된 간헐적 503을 재현하거나 방지하지 못한다(순수 회귀 방지용).
    const [logoutResponse] = await Promise.all([
      page.waitForResponse((res) => res.url().endsWith("/api/auth/logout") && res.request().method() === "POST"),
      page.getByRole("button", { name: "로그아웃" }).click(),
    ]);
    expect(logoutResponse.ok()).toBe(true);
    await expect(page).toHaveURL(/\/ko\/login$/);

    await page.goto("/ko/dashboard");
    await expect(page).toHaveURL(/\/ko\/login$/);
  });
});
