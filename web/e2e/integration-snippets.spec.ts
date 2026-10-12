import { test, expect } from "@playwright/test";

test("authenticated integration snippet preview", async ({ page }) => {
  await page.goto("/ko/login");
  await page.getByLabel("이메일").fill("snippets@example.com");
  await page.getByLabel("비밀번호").fill("hunter2-secret");
  await page.getByRole("button", { name: "로그인", exact: true }).click();
  await expect(page).toHaveURL(/\/ko\/dashboard$/);
  await page.route("**/api/integrations/snippets", (route) =>
    route.fulfill({
      json: {
        snippets: [
          {
            fileName: "ci.yml",
            format: "yaml",
            body: "swiftregistry mirror check --deny-public-host",
            caveats: [{ code: "xcodecloud.authNotGuaranteed", message: "원문", parameters: {} }],
          },
        ],
      },
    }),
  );
  await page.getByRole("link", { name: "CI 통합 스니펫", exact: true }).click();
  await expect(page).toHaveURL(/\/ko\/dashboard\/integrations\/snippets$/);
  await expect(page.getByRole("heading", { name: "CI 통합 스니펫", exact: true })).toBeVisible();
  await page.getByLabel("레지스트리 URL").fill("https://registry.example.com");
  await page.getByRole("button", { name: "미리보기 생성" }).click();
  await expect(page.getByRole("heading", { name: "ci.yml" })).toBeVisible();
  await expect(page.getByText("swiftregistry mirror check --deny-public-host", { exact: true })).toBeVisible();
  await expect(page.getByText(/^Xcode Cloud 에서 비공개 레지스트리의 인증은 보장되지 않습니다/)).toBeVisible();
});
