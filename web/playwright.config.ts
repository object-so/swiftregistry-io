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
    // E2E는 mock 기반 단일 호스트로 돈다. NEXT_PUBLIC_APP_BASE_URL을 빈 값으로 고정해 middleware
    // 호스트 게이팅을 결정적으로 끈다 — direnv/.env(.env.example의 http://localhost:3000)가 로드돼 있어도
    // /ko/login·/ko/signup·/ko/dashboard 가 다른 호스트로 redirect되지 않게(Codex #206). NEXT_PUBLIC_*는
    // 빌드 타임에 인라인되므로 로컬은 이 env로 빌드부터 수행하고, CI는 build 스텝(동일 env)의 .next를 재사용한다.
    command: process.env.CI
      ? "pnpm run start"
      : "pnpm run build && pnpm run start",
    url: baseURL,
    reuseExistingServer: !process.env.CI,
    timeout: 180_000,
    // ALLOW_SINGLE_HOST_DEV: middleware.ts는 APP_HOST 미설정 시 fail-closed(404)가 기본이라
    // (#264 PR #266), 이 의도적 단일 호스트 E2E 모드는 명시 opt-in이 필요하다.
    env: {
      PORT: String(PORT),
      NEXT_PUBLIC_APP_BASE_URL: "",
      ALLOW_SINGLE_HOST_DEV: "true",
    },
  },
});
