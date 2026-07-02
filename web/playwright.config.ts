import { defineConfig, devices } from "@playwright/test";

// E2E 수용 테스트(#70). 전부 mock 데이터 기반이라 백엔드 없이 결정적으로 실행된다.
// - NEXT_PUBLIC_APP_BASE_URL 미설정 → middleware 호스트 게이팅 비활성(단일 호스트) → 대시보드·로그인 등
//   앱 세그먼트가 localhost에서 그대로 열린다.
// - colorScheme 'dark' 고정 → layout FOUC 스크립트는 저장된 테마가 없을 때 시스템 설정을 읽으므로,
//   이를 dark로 고정해 초기 테마를 결정적으로 만든다.
const PORT = Number(process.env.E2E_PORT ?? 3100);
const baseURL = `http://127.0.0.1:${PORT}`;

export default defineConfig({
  testDir: "./e2e",
  fullyParallel: true,
  forbidOnly: !!process.env.CI,
  retries: process.env.CI ? 1 : 0,
  workers: process.env.CI ? 1 : undefined,
  reporter: process.env.CI ? [["github"], ["list"]] : "list",
  use: {
    baseURL,
    colorScheme: "dark",
    // CodeBlock 복사 버튼 검증 — clipboard.writeText 성공 경로를 타도록 권한 부여(localhost=보안 컨텍스트).
    permissions: ["clipboard-read", "clipboard-write"],
    trace: "on-first-retry",
  },
  projects: [{ name: "chromium", use: { ...devices["Desktop Chrome"] } }],
  webServer: {
    // 프로덕션 빌드 산출물(.next)로 서빙 — 결정적. .next 선행 필요:
    // CI는 앞선 build 스텝이, 로컬은 `pnpm build`가 만든다(없으면 next start가 명확히 실패).
    command: "pnpm run start",
    url: baseURL,
    reuseExistingServer: !process.env.CI,
    timeout: 120_000,
    env: { PORT: String(PORT) },
  },
});
