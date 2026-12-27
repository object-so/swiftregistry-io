import { test, expect } from "./public-registry";
import { expectScreen, expectVariant, messages, screenCases, useScreen } from "./screen";

// #70 회귀 스모크 — 테마 토글·로케일 전환·기본 a11y 어포던스. mock 기반 결정적 실행.
test.describe("테마·로케일·a11y 스모크", () => {
  test("테마 토글이 html[data-theme]를 dark↔light로 바꾼다", async ({ page }) => {
    await page.goto("/ko");
    const html = page.locator("html");
    await expect(html).toHaveAttribute("data-theme", "dark");
    const toggle = page.getByRole("button", { name: "테마 전환" });
    await toggle.click();
    await expect(html).toHaveAttribute("data-theme", "light");
    await toggle.click();
    await expect(html).toHaveAttribute("data-theme", "dark");
  });

  test("언어 전환이 경로와 html[lang]을 바꾼다", async ({ page }) => {
    await page.goto("/ko");
    await expect(page.locator("html")).toHaveAttribute("lang", "ko");
    // LangToggle 커스텀 combobox는 로케일마다 aria-label이 바뀌므로 combobox 롤로 잡는다(로케일 무관).
    const langSelect = page.getByRole("combobox");
    await langSelect.click();
    await page.getByRole("option", { name: "English", exact: true }).click();
    await expect(page).toHaveURL(/\/en(\/|$)/);
    await expect(page.locator("html")).toHaveAttribute("lang", "en");
    await page.getByRole("combobox").click();
    await page.getByRole("option", { name: "日本語", exact: true }).click();
    await expect(page).toHaveURL(/\/ja(\/|$)/);
    await expect(page.locator("html")).toHaveAttribute("lang", "ja");
  });

  for (const [locale, title] of [["ko", "페이지를 찾을 수 없습니다"], ["en", "Page not found"], ["ja", "ページが見つかりません"]] as const) {
    test(`일치하는 경로가 없는 주소도 언어별 404를 보여 준다(${locale})`, async ({ page }) => {
      const response = await page.goto(`/${locale}/this-page-does-not-exist/deeper`);
      expect(response?.status()).toBe(404);
      await expect(page.locator("html")).toHaveAttribute("lang", locale);
      await expect(page.locator("html")).toHaveAttribute("data-theme", "dark");
      await expect(page.getByRole("heading", { level: 1, name: title, exact: true })).toBeVisible();
      await expect(page.getByRole("link", { name: /Swift Registry/ }).first()).toBeVisible();
    });
  }

  for (const locale of ["ko", "en", "ja"] as const) {
    test(`홈 렌더 스모크(${locale})`, async ({ page }) => {
      await page.goto(`/${locale}`);
      await expect(page.locator("html")).toHaveAttribute("lang", locale);
      // 공통 크롬(워드마크 링크)이 뜬다 — 로케일 무관 앵커.
      await expect(
        page.getByRole("link", { name: /Swift Registry/ }).first(),
      ).toBeVisible();
    });
  }

  test("a11y 스모크 — 라벨·라이브영역·포커스 가능한 코드영역", async ({ page }) => {
    // 폼 입력은 접근 가능한 이름을 가진다(getByLabel 성공 = 라벨이 연결됨).
    await page.goto("/ko/login");
    await expect(page.getByLabel("이메일")).toBeVisible();
    await expect(page.getByLabel("비밀번호")).toBeVisible();

    // 가로 스크롤 코드영역은 키보드 조작 가능(role=region + tabindex, WCAG 2.1.1)하고 접근명을 가진다.
    await page.goto("/ko/packages/acme/widgets");
    const region = page.getByRole("region", { name: /코드/ }).first();
    await expect(region).toHaveAttribute("tabindex", "0");

    // 헤더 컨트롤은 접근 가능한 이름을 가진다.
    await page.goto("/ko");
    await expect(page.getByRole("button", { name: "테마 전환" })).toBeVisible();
    await expect(page.getByLabel("언어 선택")).toBeVisible();
  });
});

// Revisit the exact unmatched URL that was missing from the final design comparison.
for (const { locale, theme, width, height } of screenCases) {
  for (const reducedMotion of ["no-preference", "reduce"] as const) {
    test(`localized missing document ${locale} ${theme} ${width}x${height} ${reducedMotion}`, async ({ page }, info) => {
      await useScreen(page, { theme, width, height });
      await page.emulateMedia({ reducedMotion });
      const result = await page.goto(`/${locale}/this-page-does-not-exist-607`);
      expect(result?.status()).toBe(404);
      expect(result?.headers()["cache-control"]).toContain("no-store");
      const text = messages(locale).error;
      await expectVariant(page, locale, theme);
      const main = page.getByRole("main");
      await expectScreen(page, main.getByRole("heading", { name: text.title, level: 1, exact: true }));
      await expect(main.getByText(text.body, { exact: true })).toBeVisible();
      await expect(main.getByRole("link", { name: text.home, exact: true })).toHaveAttribute("href", `/${locale}`);
      await expect(main.getByRole("link", { name: text.status, exact: true })).toHaveAttribute("href", `/${locale}/status`);
      await page.screenshot({ path: info.outputPath(`error__${locale}__${theme}__${width}__${reducedMotion === "reduce" ? "reduce" : "normal"}.png`), fullPage: true });
    });
  }
}
