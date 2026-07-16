import { test, expect } from "@playwright/test";

// #70 Phase 6 수용 시나리오 — 가입 → 로그인 → 조직·scope 생성 → 릴리스 확인 → 설정 복사 → 대시보드 메트릭.
// 전부 mock 데이터로 결정적 실행(server/API 불필요). 값 기반 앵커(99.98%, LinkedList, 1.1.0 등)는 로케일 무관.
test("수용 플로우: 가입→로그인→조직 생성→릴리스→설정 복사→대시보드 메트릭", async ({
  page,
}) => {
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
    await page.getByRole("button", { name: "로그인" }).click();
    await expect(page).toHaveURL(/\/ko\/dashboard$/);
    await expect(
      page.getByRole("heading", { name: "안녕하세요, Alex님" }),
    ).toBeVisible();
  });

  await test.step("조직·scope 생성 — 성공 시 발행 명령 안내", async () => {
    await page.goto("/ko/dashboard/new");
    await page.getByRole("textbox", { name: "조직 이름" }).fill("Acme");
    // 'slug' 라벨은 체크박스 힌트("…슬러그와 같은…")에도 등장하므로 textbox 롤로 좁힌다.
    await page.getByRole("textbox", { name: "슬러그" }).fill("acme");
    // scope 점유 체크박스는 기본 ON — 성공 화면에 발행 CLI 안내가 뜬다.
    await page.getByRole("button", { name: "만들기" }).click();
    await expect(page.getByText("조직을 만들었습니다")).toBeVisible();
    await expect(
      page.getByText(/swift package-registry publish acme\./),
    ).toBeVisible();
  });

  await test.step("릴리스 확인 — 공개 패키지 상세", async () => {
    await page.goto("/ko/packages/mona/LinkedList");
    await expect(page.getByRole("heading", { name: /LinkedList/ })).toBeVisible();
    await expect(page.getByRole("heading", { name: "릴리스" })).toBeVisible();
    // 1.1.0·1.0.0 은 릴리스 목록에만 등장(latest·의존성 스니펫의 1.2.0 과 구분되는 고유 앵커).
    await expect(page.getByText("1.1.0")).toBeVisible();
    await expect(page.getByText("1.0.0")).toBeVisible();
  });

  await test.step("설정 명령 복사 — clipboard 피드백", async () => {
    // 상세 페이지의 첫 CodeBlock(레지스트리 등록 명령) 복사 → 버튼 라벨이 '복사됨'으로 바뀐다.
    await page.getByRole("button", { name: "복사" }).first().click();
    await expect(page.getByRole("button", { name: "복사됨" })).toBeVisible();
  });

  await test.step("대시보드 메트릭 표시", async () => {
    await page.goto("/ko/dashboard");
    await expect(page.getByText("99.98%")).toBeVisible();
    await expect(page.getByText("1.2M")).toBeVisible();
    await expect(page.getByText("318")).toBeVisible();
  });
});
