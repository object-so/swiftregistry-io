import { test, expect } from "./public-registry";
import { readFileSync } from "node:fs";
import type { Dictionary } from "../lib/i18n";
const dictionary = JSON.parse(readFileSync(new URL("../messages/ko.json", import.meta.url), "utf8")) as Dictionary;

// #70 Phase 6 수용 시나리오 — 가입 → 로그인 → 조직·scope 생성 → 릴리스 확인 → 설정 복사 → 대시보드 메트릭.
// 인증·공개 레지스트리 API는 테스트 전용 fixture로 결정적 실행한다. 실제 Vapor/운영 검증은 아니다.
test("수용 플로우: 가입→로그인→조직 생성→릴리스→설정 복사→대시보드 메트릭", async ({
  page,
}) => {
  let createdOrgID = "";
  await test.step("가입 — enumeration-safe 안내 메시지", async () => {
    await page.goto("/ko/signup");
    await page.getByLabel("이메일").fill("dev@example.com");
    await page.getByLabel("비밀번호").fill("hunter2-secret");
    await page.getByRole("button", { name: "가입하기" }).click();
    // 계정 존재 여부를 노출하지 않는 고정 안내(WCAG live region). #235부터 signup이 실제
    // POST /api/auth/signup을 호출한다(e2e/mock-api-server.mjs가 항상 202로 응답).
    await expect(page.getByRole("status")).toContainText("가입 요청이 접수");
  });

  await test.step("로그인 — 대시보드로 이동", async () => {
    await page.goto("/ko/login");
    await page.getByLabel("이메일").fill("dev@example.com");
    await page.getByLabel("비밀번호").fill("hunter2-secret");
    await page.getByRole("button", { name: "로그인", exact: true }).click();
    await expect(page).toHaveURL(/\/ko\/dashboard$/);
    await expect(
      page.getByRole("heading", { name: dictionary.dash.noMemberships }),
    ).toBeVisible();
    await expect(page.getByText("Alex", { exact: true })).toBeVisible();
    await expect(page.getByText("99.98%", { exact: true })).toHaveCount(0);
  });

  await test.step("조직·scope 생성 — 패키지 준비로 연결", async () => {
    await page.goto("/ko/dashboard/new");
    await page.getByRole("textbox", { name: "조직 이름" }).fill("Acme");
    // 'slug' 라벨은 체크박스 힌트("…슬러그와 같은…")에도 등장하므로 textbox 롤로 좁힌다.
    await page.getByRole("textbox", { name: "슬러그" }).fill("acme");
    // 조직 생성만으로 게시하지 않고 선택 조직의 패키지 준비로 연결한다.
    const createdResponse = page.waitForResponse(response => response.request().method() === "POST" && new URL(response.url()).pathname === "/api/orgs");
    await page.getByRole("button", { name: "만들기" }).click();
    createdOrgID = (await (await createdResponse).json()).id;
    await expect(page.getByText("조직을 만들었습니다")).toBeVisible();
    await expect(page.getByRole("link", { name: `${dictionary.dash.packageManagement.prepare.title} →`, exact: true }))
      .toHaveAttribute("href", `/ko/dashboard/packages/new?org=${createdOrgID}`);
    await expect(page.getByText(/swift package-registry publish acme\./)).toHaveCount(0);
    await expect(page.getByRole("link", { name: "대시보드 →", exact: true })).toHaveAttribute("href", `/ko/dashboard?org=${createdOrgID}`);
  });

  await test.step("릴리스 확인 — 공개 패키지 상세", async () => {
    await page.goto("/ko/packages/acme/widgets");
    await expect(page.getByRole("heading", { name: "acme.widgets" })).toBeVisible();
    await expect(page.getByRole("heading", { name: "릴리스" })).toBeVisible();
    // 실제 registry adapter가 받은 canonical 버전을 표시한다.
    await expect(page.getByRole("link", { name: "1.1.0", exact: true })).toBeVisible();
    await expect(page.getByRole("link", { name: "1.0.0", exact: true })).toBeVisible();
    await page.getByRole("link", { name: "1.2.0", exact: true }).click();
    await expect(page.getByText("사용 가능", { exact: true })).toBeVisible();
    await page.getByRole("link", { name: "← acme.widgets", exact: true }).click();
    await expect(page.getByRole("link", { name: "1.2.0", exact: true })).toBeVisible();
  });

  await test.step("설정 명령 복사 — clipboard 피드백", async () => {
    // 상세 페이지의 첫 CodeBlock(레지스트리 등록 명령) 복사 → 버튼 라벨이 '복사됨'으로 바뀐다.
    await page.getByRole("button", { name: "복사" }).first().click();
    await expect(page.getByRole("button", { name: "복사됨" })).toBeVisible();
  });

  await test.step("대시보드 메트릭 표시", async () => {
    await page.goto("/ko/dashboard");
    await expect(page).toHaveURL(url => url.pathname === "/ko/dashboard" && url.searchParams.get("org") === createdOrgID);
    await expect(page.getByText("99.98%")).toBeVisible();
    await expect(page.getByText("1.2M")).toBeVisible();
    await expect(page.getByText("318")).toBeVisible();
  });
});
