import { mkdtempSync, realpathSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { defineConfig, devices } from "@playwright/test";

// E2E 수용 테스트(#70). 백엔드(Vapor) 없이 결정적으로 실행된다 — auth(login/logout/me)는
// e2e/mock-api-server.mjs(결정적 mock, #222)가 담당하고, 공개 패키지는 registry-fixture.mjs를 서버/브라우저가 공유하고 나머지는 lib/api/mock.ts.
// - NEXT_PUBLIC_APP_BASE_URL을 self(baseURL)로 고정 → middleware 호스트 게이팅이 켜져도 요청 Host와
//   일치해 그대로 통과(#206) — 빈 값이면 client.ts의 resolveBaseUrl이 즉시 던지므로(#222 로그인
//   연동 후) 더 이상 빈 값을 쓸 수 없다. NEXT_PUBLIC_*는 빌드 타임 인라인이므로 로컬은 이 env로
//   빌드부터 수행하고, CI는 build 스텝(동일 env — ci.yml과 여기 값이 일치해야 함)의 .next를 재사용한다.
// - colorScheme 'dark' 고정 → layout FOUC 스크립트는 저장된 테마가 없을 때 시스템 설정을 읽으므로,
//   이를 dark로 고정해 초기 테마를 결정적으로 만든다.
const PORT = Number(process.env.E2E_PORT ?? 3100);
const baseURL = `http://127.0.0.1:${PORT}`;
const API_PORT = Number(process.env.E2E_API_PORT ?? 3101);
const apiInternalUrl = `http://127.0.0.1:${API_PORT}`;

// 웹 서버, 모의 API, 브라우저 프로필은 이 실행의 E2E_RUN_DIR을 물려받는다(#607). 워커는 이 설정을 다시 읽으므로 주 프로세스만 만든다.
if (!process.env.TEST_WORKER_INDEX) {
  const run = `${process.env.GITHUB_RUN_ID ?? "local"}-${process.env.GITHUB_RUN_ATTEMPT ?? process.pid}`;
  const directory = mkdtempSync(join(realpathSync(tmpdir()), `sr-e2e-${run}-`));
  process.env.E2E_RUN_DIR = process.env.TMPDIR = directory;
  // 여기서 던지면 Playwright가 뒤에 등록한 종료 처리(웹 서버 정리)가 실행되지 않는다.
  process.on("exit", () => { try { rmSync(directory, { recursive: true, force: true }); } catch { /* 남은 디렉터리는 다음 실행과 이름이 겹치지 않는다 */ } });
  // Playwright는 SIGINT에서만 웹 서버를 정리한다. 다른 종료 신호도 같은 경로로 보낸다.
  for (const signal of ["SIGTERM", "SIGHUP"] as const) process.once(signal, () => process.kill(process.pid, "SIGINT"));
}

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
  webServer: [
    {
      // auth mock — next 서버보다 먼저 떠서 API_INTERNAL_URL이 가리킬 수 있어야 한다.
      command: `node e2e/mock-api-server.mjs`,
      url: `${apiInternalUrl}/api/auth/me`,
      reuseExistingServer: !process.env.CI,
      timeout: 30_000,
      env: { PORT: String(API_PORT) },
    },
    {
      command: process.env.CI
        ? "pnpm run start"
        : "pnpm run build && pnpm run start",
      url: baseURL,
      reuseExistingServer: !process.env.CI,
      timeout: 180_000,
      env: {
        PORT: String(PORT),
        ADMIN_ORIGIN: `https://admin.localhost:${PORT}`,
        NEXT_PUBLIC_APP_BASE_URL: baseURL,
        NEXT_PUBLIC_REGISTRY_BASE_URL: "https://registry.example.test",
        // 서버 전용(빌드타임 인라인 아님) — dashboard 인증 가드(next/headers 쿠키 forward)와
        // next.config.ts rewrites(브라우저 /api/* 프록시) 둘 다 mock-api-server를 가리킨다.
        API_INTERNAL_URL: apiInternalUrl,
        // e2e는 production 빌드로 돌지만 가입 흐름을 검증하므로 연다.
        SIGNUP_ENABLED: "true",
      },
    },
  ],
});
