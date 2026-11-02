import { createServer } from "node:http";
import { registryFixture } from "./registry-fixture.mjs";

// E2E 전용 결정적 auth API mock(#222). playwright.config.ts가 `API_INTERNAL_URL`로 이 서버를 가리켜,
// 브라우저 fetch(rewrites 경유)와 서버 컴포넌트 fetch(dashboard 인증 가드) 둘 다 실제 쿠키 왕복
// (Set-Cookie → 브라우저 저장 → 다음 요청에 Cookie 헤더) 을 그대로 거치게 한다 — 이게 진짜로 깨지기
// 쉬운 지점이라, 폼 제출만 흉내 내는 컴포넌트 렌더 테스트로는 커버되지 않는다.
const PORT = Number(process.env.PORT ?? 3101);
const SESSION_COOKIE = "swr_session";
const FAKE_SESSION_VALUE = "e2e-fake-session";
const CSRF_TOKEN = "n".repeat(32) + "." + "a".repeat(64);

// web/lib/api/mock.ts의 mockMe와 동일한 값 — 대시보드 e2e 어서션("안녕하세요, Alex님")이 그대로 통과한다.
const ME = {
  user: {
    id: "00000000-0000-0000-0000-000000000001",
    email: "dev@example.com",
    name: "Alex",
  },
  memberships: [
    {
      organizationID: "00000000-0000-0000-0000-0000000000a1",
      slug: "acme",
      name: "Acme",
      role: "owner",
    },
  ],
};

function hasSessionCookie(req) {
  const cookieHeader = req.headers.cookie ?? "";
  return cookieHeader
    .split(";")
    .map((part) => part.trim())
    .some((part) => part === `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}` || part === `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}-signing`);
}

function sendJson(res, status, body, headers = {}) {
  res.writeHead(status, { "Content-Type": "application/json", ...headers });
  res.end(JSON.stringify(body));
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    let raw = "";
    req.on("data", (chunk) => (raw += chunk));
    req.on("end", () => {
      try {
        resolve(raw ? JSON.parse(raw) : {});
      } catch (err) {
        reject(err);
      }
    });
    req.on("error", reject);
  });
}

const server = createServer(async (req, res) => {
  const { method, url } = req;
  if (method === "GET" && url === "/api/auth/capabilities") {
    sendJson(res, 200, { passwordReset: false, emailVerification: false }, { "Cache-Control": "no-store" });
    return;
  }
  if (["GET", "HEAD"].includes(method) && url.startsWith("/acme/")) {
    if (req.headers.cookie || req.headers.authorization) {
      sendJson(res, 500, { status: 500, title: "Public registry credential leak" });
      return;
    }
    const reply = registryFixture(url);
    res.writeHead(reply.status, reply.headers);
    res.end(method === "HEAD" ? undefined : JSON.stringify(reply.body));
    return;
  }
  if (method === "GET" && url === "/api/auth/csrf") {
    sendJson(res, 200, { token: CSRF_TOKEN }, { "Set-Cookie": `swr_csrf=${CSRF_TOKEN}; Path=/; SameSite=Lax`, "Cache-Control": "no-store" });
    return;
  }
  if (!["GET", "HEAD", "OPTIONS"].includes(method) && req.headers["x-csrf-token"] !== CSRF_TOKEN) {
    sendJson(res, 403, { title: "Forbidden", status: 403 });
    return;
  }

  const billingMatch = url.match(/^\/api\/orgs\/00000000-0000-0000-0000-0000000000a1\/billing(?:\/(customer-key|authorize|cancel))?$/);
  if (billingMatch) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const action = billingMatch[1];
    if (method === "POST" && action === "customer-key") {
      sendJson(res, 200, { customerKey: "synthetic-customer-key-00000000001" }); return;
    }
    if ((method === "GET" && !action) || (method === "POST" && ["cancel", "authorize"].includes(action))) {
      sendJson(res, 200, { tier: action === "cancel" ? "free" : "pro", status: action === "cancel" ? "canceled" : "active",
        currentPeriodStart: "2026-11-01T00:00:00Z", currentPeriodEnd: "2026-12-01T00:00:00Z",
        storageBytes: 2500000000, transferBytes: 101000000000,
        storageLimitBytes: 10000000000, transferLimitBytes: 100000000000, overageWon: 100 }); return;
    }
    sendJson(res, 405, { status: 405 }); return;
  }

  if (method === "POST" && url === "/api/auth/signup") {
    // 실제 서버(`AuthController.signup`)와 동일하게 입력과 무관하게 항상 202 + 고정 메시지
    // (계정 존재 여부를 노출하지 않는 enumeration-safe 계약, #235).
    await readJsonBody(req).catch(() => ({}));
    sendJson(res, 202, { message: "가입 요청이 접수되었습니다." });
    return;
  }

  if (method === "POST" && url === "/api/auth/login") {
    // 실패 케이스 e2e 검증용 — 이 이메일만 401(그 외는 전부 성공, credential 검증 없음).
    const body = await readJsonBody(req).catch(() => ({}));
    if (body.email === "wrong@example.com") {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
      return;
    }
    sendJson(res, 200, ME, {
      "Set-Cookie": `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}${body.email === "signing@example.com" ? "-signing" : ""}; Path=/; HttpOnly; SameSite=Lax`,
    });
    return;
  }

  if (method === "POST" && url === "/api/auth/logout") {
    res.writeHead(204, {
      "Set-Cookie": `${SESSION_COOKIE}=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0`,
    });
    res.end();
    return;
  }

  if (method === "GET" && url === "/api/auth/me") {
    if (hasSessionCookie(req)) {
      sendJson(res, 200, ME);
    } else {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
    }
    return;
  }

  if (method === "GET" && url === "/api/orgs") {
    // 서명 테스트용 세션만 고정 조직을 반환한다. 다른 테스트는 빈 목록을 유지한다.
    if (hasSessionCookie(req)) {
      sendJson(res, 200, (req.headers.cookie ?? "").split(";").some(part => part.trim() === `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}-signing`)
        ? [{ id: ME.memberships[0].organizationID, name: "Acme", slug: "acme", role: "owner" }] : []);
    } else {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
    }
    return;
  }

  if (method === "POST" && url === "/api/orgs") {
    if (!hasSessionCookie(req)) {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
      return;
    }
    const body = await readJsonBody(req).catch(() => ({}));
    sendJson(res, 201, {
      id: "00000000-0000-0000-0000-0000000000a1",
      name: body.name ?? "",
      slug: body.slug ?? "",
      role: "owner",
      claimedScope: body.claimScope ? body.slug : null,
      createdAt: "2026-07-14T00:00:00Z",
    });
    return;
  }

  if (method === "GET" && /^\/api\/orgs\/[^/]+\/packages$/.test(url)) {
    // GET /api/orgs가 항상 빈 배열이라(#222) 이 mock 자체는 현재 e2e에서 호출되지 않지만,
    // getPackagesForOrgs()가 org별로 이 경로를 조회하므로 형태를 맞춰둔다.
    if (hasSessionCookie(req)) {
      sendJson(res, 200, []);
    } else {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
    }
    return;
  }

  sendJson(res, 404, { type: "about:blank", title: "Not Found", status: 404 });
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`[e2e mock api] listening on http://127.0.0.1:${PORT}`);
});
