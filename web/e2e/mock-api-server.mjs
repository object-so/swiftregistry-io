import { signature, inventory } from "./release-signature-fixture.mjs";
import { randomUUID } from "node:crypto";
import { createServer } from "node:http";
import { registryFixture } from "./registry-fixture.mjs";
import { incidentFixture } from "./incident-fixture.mjs";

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

// Dedicated, read-only fixtures for organization-roles.spec.ts.
const roleMatrixOrganizations = [
  { id: "00000000-0000-0000-0000-0000000000d1", slug: "matrix-owner", name: "Matrix Owner", role: "owner", claimedScope: "matrixowner" },
  { id: "00000000-0000-0000-0000-0000000000d2", slug: "matrix-admin", name: "Matrix Admin", role: "admin", claimedScope: "matrixadmin" },
  { id: "00000000-0000-0000-0000-0000000000d3", slug: "matrix-member", name: "Matrix Member", role: "member", claimedScope: "matrixmember" },
];
const roleMatrixSessions = new Map([
  ["e2e-organization-roles-empty", []],
  ["e2e-organization-roles-single", roleMatrixOrganizations.slice(0, 1)],
  ["e2e-organization-roles-many", roleMatrixOrganizations],
]);

const createdOrganizations = new Map();
const createdPackages = new Map();
const sessionValue = req => (req.headers.cookie ?? "").match(/(?:^|;\s*)swr_session=([^;]+)/)?.[1] ?? "";
function organizationsForSession(session) {
  if (roleMatrixSessions.has(session)) return roleMatrixSessions.get(session);
  // shortcut: synthetic sessions model one created org; extend when multi-org mock E2E is added.
  if (createdOrganizations.has(session)) return [createdOrganizations.get(session)];
  const seeded = session === `${FAKE_SESSION_VALUE}-signing` || /^e2e-(?:account-team|packages-signing|observe-integrate)-[a-zA-Z0-9-]+$/.test(session);
  return seeded ? [{ id: ME.memberships[0].organizationID, name: "Acme", slug: "acme", role: "owner", claimedScope: "acme" }] : [];
}
function meForSession(session) {
  return { ...ME, memberships: organizationsForSession(session).map(org => ({ organizationID: org.id, name: org.name, slug: org.slug, role: org.role })) };
}

function hasSessionCookie(req) {
  if (roleMatrixSessions.has(sessionValue(req))) return true;
  const cookieHeader = req.headers.cookie ?? "";
  return cookieHeader
    .split(";")
    .map((part) => part.trim())
    .some((part) => part === `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}` || part === `${SESSION_COOKIE}=${FAKE_SESSION_VALUE}-signing` || /^swr_session=e2e-(?:account-team|packages-signing|observe-integrate)-[a-zA-Z0-9-]+$/.test(part));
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

const billingStates = new Map();
const ssoStates = new Map();
const accountStates = new Map();
function accountSnapshot(state) {
  const hasPassword = state?.hasPassword ?? true;
  const keys = state?.passkeys ?? [{ id: "00000000-0000-0000-0000-0000000000e1", name: "Synthetic E2E passkey", createdAt: "2026-11-01T00:00:00Z", lastUsedAt: null }];
  // Wire-only UI fixtures. Native PostgreSQL/WebAuthn tests prove actual eligibility and proof enforcement.
  return { userID: ME.user.id, totpEnabled: state?.totpEnabled ?? false, hasPassword,
    passwordReauthenticationAllowed: hasPassword, ssoEnforced: false, emergencyMethodsRequired: false,
    availableProviders: [], connections: [], ssoConnections: [],
    passkeys: keys.map(key => ({ id: key.id, name: key.name, createdAt: key.createdAt, lastUsedAt: key.lastUsedAt ?? null, reauthenticationAllowed: key.reauthenticationAllowed ?? true })) };
}
const teamStates = new Map();
const tokenStates = new Map();
const packageGrantStates = new Map();
const serviceAccountStates = new Map();
function serviceAccountsForSession(req, orgID) {
  const key = sessionValue(req) + ":" + orgID;
  if (!serviceAccountStates.has(key)) serviceAccountStates.set(key, []);
  return serviceAccountStates.get(key);
}
function serviceAccountSummary(account) {
  return { id: account.id, name: account.name, disabled: account.disabled, createdBy: account.createdBy, createdAt: account.createdAt };
}
function packageGrantSubjects(req, orgID) {
  // Synthetic wire fixtures only; the PostgreSQL suite proves actual authorization and membership identity.
  return [
    { subjectType: "member", subjectID: "00000000-0000-0000-0000-0000000000e1", name: ME.user.name, role: "owner", disabled: false },
    { subjectType: "team", subjectID: "00000000-0000-0000-0000-0000000000e2", name: "Release engineers", disabled: false },
    { subjectType: "team", subjectID: "00000000-0000-0000-0000-0000000000e4", name: "Release engineers " + "long-name-".repeat(8), disabled: false },
    { subjectType: "service-account", subjectID: "00000000-0000-0000-0000-0000000000e3", name: "Suspended CI", disabled: true },
    ...serviceAccountsForSession(req, orgID).map(account => ({ subjectType: "service-account", subjectID: account.id, name: account.name, disabled: account.disabled })),
  ];
}
const TOKEN_PACKAGE_ID = "00000000-0000-0000-0000-0000000000d1";
function tokensForSession(req, organizationID) {
  const key = sessionValue(req) + ":" + organizationID;
  if (!tokenStates.has(key)) tokenStates.set(key, [{
    id: "00000000-0000-0000-0000-0000000000b1", name: "Synthetic read-only CI",
    scopes: ["package:read"], packages: [], lastUsedAt: null, expiresAt: "2027-01-01T00:00:00Z",
    revoked: false, createdAt: "2026-11-01T00:00:00Z",
  }]);
  return tokenStates.get(key);
}
function teamMemberFixtures(req) {
  const members = [{ userID: ME.user.id, name: ME.user.name, email: ME.user.email, role: "owner" }];
  if (sessionValue(req).startsWith("e2e-account-team-teams-")) members.push({ userID: "00000000-0000-0000-0000-000000000002", name: "Mina", email: "mina@example.invalid", role: "member" });
  return members;
}
const acceptedInvitations = new Set();
const pendingLogins = new Map();
// One more than AUDIT_PER_PAGE, so the screen needs a second page.
const auditHistory = Array.from({ length: 51 }, (_, index) => ({
  id: `00000000-0000-0000-0000-${String(index + 1).padStart(12, "0")}`, outcome: "success",
  createdAt: new Date(Date.UTC(2026, 10, 3, 12) - index * 3_600_000).toISOString(),
  ...[
    { action: "package.publish", subject: "acme/kit@1.0.0", actorLabel: "release-automation@example.invalid", detail: "Synthetic E2E audit event" },
    { action: "token.issued", subject: "ci-release-publish", actorLabel: "dev@example.com", detail: null },
    { action: "org.member.role_changed", subject: "release-engineering-member@example.invalid", actorLabel: "dev@example.com", detail: "member -> admin" },
    { action: "publish.signing_policy.rejected", subject: "acme/shared-networking-and-package-distribution@12.10.3-beta.1", actorLabel: null, detail: "Synthetic signing policy violation" },
  ][index % 4],
}));
const packageSigningStates = new Map();
function packageSigningState(req) {
  const session = (req.headers.cookie ?? "").match(/(?:^|;\s*)swr_session=([^;]+)/)?.[1] ?? "anonymous";
  if (!packageSigningStates.has(session)) packageSigningStates.set(session, { visibility: "public", revoked: false, issued: false, trusted: false });
  return packageSigningStates.get(session);
}
function signingCertificate(state) {
  return { id: "ca-cert", organizationID: ME.memberships[0].organizationID,
    subject: "acme package signing", issuer: "Registry CA", fingerprint: "a".repeat(64), publicKeyFingerprint: "b".repeat(64),
    serial: "01020304", notBefore: "2026-01-01T00:00:00Z", notAfter: "2027-01-01T00:00:00Z", eku: ["codeSigning"],
    chain: ["acme package signing", "Registry CA"], status: state.revoked ? "revoked" : "active",
    approvalStatus: state.revoked ? "revoked" : "active", kind: "publisherSignature", pem: "",
    decision: state.revoked ? "revoked" : "valid", diagnostic: { severity: "OK", title: "Valid" },
    signedReleases: [{ scope: "acme", name: "kit", version: "1.0.0" }] };
}

const observationStates = new Map();
const observationEvents = ["release.published", "token.expiring", "certificate.expiring", "usage.limit", "supply_chain.policy_alert"];
function observationState(req, orgID) {
  // SSR forwards only the session. Browser mutations include an extra CSRF cookie.
  const key = sessionValue(req) + ":" + orgID;
  if (!observationStates.has(key)) observationStates.set(key, { hooks: [], preferences: observationEvents.map(event => ({ event, email: false })), deliveries: [] });
  return observationStates.get(key);
}

const server = createServer(async (req, res) => {
  const { method, url } = req;
  // Each demotion test owns one mutable copy of the single-owner session.
  if (/^e2e-organization-roles-demotion-[a-z0-9-]+$/.test(sessionValue(req)) && !roleMatrixSessions.has(sessionValue(req))) {
    roleMatrixSessions.set(sessionValue(req), roleMatrixOrganizations.slice(0, 1));
  }
  const requestURL = new URL(url, "http://127.0.0.1");
  if (method === "GET" && requestURL.pathname === "/api/operator/auth/me") {
    const correctHost = req.headers.host === "admin.localhost:" + (process.env.E2E_PORT ?? "3100");
    if (!correctHost || req.headers.cookie !== "__Host-swr_operator_session=operator-html-fixture" || req.headers.authorization) {
      sendJson(res, 401, {}, { "Cache-Control": "private, no-store" }); return;
    }
    sendJson(res, 200, {
      account: { id: "00000000-0000-0000-0000-0000000000e1", name: "Overview fixture", email: "overview@example.invalid", roles: ["auditor"] },
      roleTargets: [{ id: "00000000-0000-0000-0000-0000000000e2", email: "not-for-overview@example.invalid" }],
    }, { "Cache-Control": "private, no-store" }); return;
  }
  if (method === "GET" && requestURL.pathname.startsWith("/api/status/incidents")) {
    const headers = { "Content-Version": "1", "Cache-Control": "no-store" };
    if (req.headers.cookie || req.headers.authorization) { sendJson(res, 400, { status: 400 }, headers); return; }
    if (requestURL.pathname === "/api/status/incidents") { sendJson(res, 200, { incidents: [incidentFixture] }, headers); return; }
    if (requestURL.pathname === `/api/status/incidents/${incidentFixture.id}`) { sendJson(res, 200, incidentFixture, headers); return; }
    sendJson(res, 404, { status: 404, type: "tag:swiftregistry.io,2026-10-16:registry-resource-not-found", title: "Not Found" }, { ...headers, "Content-Type": "application/problem+json" }); return;
  }
  const orgListing = /^\/api\/orgs\/([^/]+)\/(scopes|audit|tokens)$/.exec(requestURL.pathname);
  if (orgListing && method === "GET") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const organization = organizationsForSession(sessionValue(req)).find(org => org.id === orgListing[1]);
    if (!organization) { sendJson(res, 404, { status: 404 }); return; }
    if (orgListing[2] === "scopes") {
      sendJson(res, 200, organization.claimedScope ? [{ name: organization.claimedScope, createdAt: "2026-11-01T00:00:00Z" }] : []); return;
    }
    if (orgListing[2] === "tokens") {
      sendJson(res, 200, tokensForSession(req, organization.id), { "Cache-Control": "private, no-store" }); return;
    }
    const page = Number(requestURL.searchParams.get("page") ?? 1);
    const perPage = Number(requestURL.searchParams.get("perPage") ?? 50);
    if (!Number.isInteger(page) || page < 1 || !Number.isInteger(perPage) || perPage < 1 || perPage > 100) {
      sendJson(res, 400, { status: 400 }); return;
    }
    const events = sessionValue(req) === "e2e-packages-signing-audit-history" ? auditHistory : [{ id: "00000000-0000-0000-0000-0000000000c1", action: "package.publish", subject: "acme/kit@1.0.0", outcome: "success", actorLabel: "synthetic@example.com", detail: "Synthetic E2E audit event", createdAt: "2026-11-03T00:00:00Z" }];
    const action = requestURL.searchParams.get("action");
    sendJson(res, 200, events.filter(event => action === null || event.action === action).slice((page - 1) * perPage, page * perPage)); return;
  }
  const tokenWrite = /^\/api\/orgs\/([^/]+)\/tokens(?:\/([^/]+))?$/.exec(requestURL.pathname);
  if (tokenWrite && ["POST", "DELETE"].includes(method)) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const organization = organizationsForSession(sessionValue(req)).find(org => org.id === tokenWrite[1]);
    if (!organization || organization.role !== "owner") { sendJson(res, 404, { status: 404 }); return; }
    if (req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    if ((method === "POST" && tokenWrite[2]) || (method === "DELETE" && !tokenWrite[2])) {
      sendJson(res, 405, { status: 405 }); return;
    }
    const tokens = tokensForSession(req, organization.id);
    if (method === "POST" && !tokenWrite[2]) {
      const body = await readJsonBody(req);
      // Synthetic wire responses only; PostgreSQL tests prove actual cap and scope enforcement.
      const row = { id: randomUUID(), name: body.name, scopes: body.scopes, packages: body.packages ?? [],
        lastUsedAt: null, expiresAt: body.expiresAt ?? null, revoked: false, createdAt: "2026-11-03T00:00:00Z" };
      tokens.unshift(row);
      sendJson(res, 201, { ...row, token: "swr_fixture_token_" + randomUUID() }, { "Cache-Control": "private, no-store" }); return;
    }
    const token = tokens.find(item => item.id === tokenWrite[2]);
    if (!token) { sendJson(res, 404, { status: 404 }); return; }
    token.revoked = true; token.revokedAt = "2026-11-03T00:00:00Z";
    res.writeHead(204); res.end(); return;
  }
  const serviceRoute = /^\/api\/orgs\/([^/]+)\/service-accounts(?:\/([^/]+)(?:\/credentials(?:\/([^/]+)(?:\/(rotate))?)?)?)?$/.exec(requestURL.pathname);
  if (serviceRoute) {
    // In-memory wire fixtures, never a substitute for the real PostgreSQL authorization tests.
    res.setHeader("Cache-Control", "private, no-store"); res.setHeader("Vary", "Cookie, Authorization");
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const [, orgID, accountID, credentialID, rotation] = serviceRoute;
    const org = organizationsForSession(sessionValue(req)).find(item => item.id === orgID && item.role === "owner");
    if (!org) { sendJson(res, 404, { status: 404 }); return; }
    if (!["GET", "HEAD"].includes(method) && req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    const accounts = serviceAccountsForSession(req, orgID);
    const validName = value => typeof value === "string" && value === value.trim() && [...value].length > 0 && [...value].length <= 100 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(value);
    if (!accountID) {
      if (method === "GET") { sendJson(res, 200, accounts.map(serviceAccountSummary)); return; }
      if (method === "POST") {
        const { name } = await readJsonBody(req);
        if (!validName(name)) { sendJson(res, 422, { status: 422 }); return; }
        if (accounts.some(account => !account.disabled && account.name === name)) { sendJson(res, 409, { status: 409 }); return; }
        const account = { id: randomUUID(), name, disabled: false, createdBy: ME.user.id, createdAt: new Date().toISOString(), credentials: [] };
        accounts.push(account); sendJson(res, 201, serviceAccountSummary(account)); return;
      }
      sendJson(res, 405, { status: 405 }); return;
    }
    const account = accounts.find(item => item.id === accountID);
    if (!account) { sendJson(res, 404, { status: 404 }); return; }
    if (!requestURL.pathname.includes("/credentials")) {
      if (method !== "PATCH") { sendJson(res, 405, { status: 405 }); return; }
      const body = await readJsonBody(req);
      if (body.name !== undefined) {
        if (!validName(body.name)) { sendJson(res, 422, { status: 422 }); return; }
      }
      const nextName = body.name ?? account.name, nextDisabled = typeof body.disabled === "boolean" ? body.disabled : account.disabled;
      if (!nextDisabled && accounts.some(item => item.id !== accountID && !item.disabled && item.name === nextName)) { sendJson(res, 409, { status: 409 }); return; }
      account.name = nextName; account.disabled = nextDisabled;
      sendJson(res, 200, serviceAccountSummary(account)); return;
    }
    if (!credentialID && method === "GET") { sendJson(res, 200, account.credentials); return; }
    const old = credentialID ? account.credentials.find(item => item.id === credentialID) : null;
    if (credentialID && !old) { sendJson(res, 404, { status: 404 }); return; }
    if (old && !rotation && method === "DELETE") {
      old.revokedAt ??= new Date().toISOString(); res.writeHead(204); res.end(); return;
    }
    if (method !== "POST" || (old && !rotation)) { sendJson(res, 405, { status: 405 }); return; }
    const now = Date.now(), body = await readJsonBody(req), overlapSeconds = body.overlapSeconds ?? 0;
    if (account.disabled || (old && (old.hasSuccessor || old.revokedAt || Date.parse(old.expiresAt) <= now || !Number.isInteger(overlapSeconds) || overlapSeconds < 0 || overlapSeconds > 86400))) { sendJson(res, 409, { status: 409 }); return; }
    const scopes = body.scopes ?? old?.scopes, caps = body.packages ?? old?.packages;
    const permissions = ["read", "publish", "admin"], canonical = permissions.map(value => "package:" + value);
    const grants = packageGrantStates.get(sessionValue(req) + ":" + orgID + ":" + org.claimedScope + ":kit") ?? [];
    const grant = grants.find(item => item.subjectType === "service-account" && item.subjectID === accountID);
    const expires = body.expiresAt == null ? now + 30 * 86400000 : Date.parse(body.expiresAt);
    if (!Array.isArray(scopes) || !scopes.length || scopes.some(scope => !canonical.includes(scope)) ||
        !Array.isArray(caps) || !caps.length || caps.length > 128 || new Set(caps.map(cap => cap.packageID)).size !== caps.length ||
        caps.some(cap => cap.packageID !== TOKEN_PACKAGE_ID || !permissions.includes(cap.permission) || !grant ||
          permissions.indexOf(cap.permission) > permissions.indexOf(grant.permission) ||
          permissions.indexOf(cap.permission) > Math.max(...scopes.map(scope => canonical.indexOf(scope)))) ||
        !Number.isFinite(expires) || expires <= now || expires > now + 90 * 86400000) { sendJson(res, 422, { status: 422 }); return; }
    if (old && (scopes.some(scope => Math.max(...old.scopes.map(item => canonical.indexOf(item))) < canonical.indexOf(scope)) ||
        caps.some(cap => !old.packages.some(item => item.packageID === cap.packageID && permissions.indexOf(item.permission) >= permissions.indexOf(cap.permission))))) { sendJson(res, 403, { status: 403 }); return; }
    const credential = { id: randomUUID(), serviceAccountID: accountID, scopes, packages: caps, hasSuccessor: false,
      issuedBy: ME.user.id, createdAt: new Date(now).toISOString(), expiresAt: new Date(expires).toISOString(),
      revokedAt: null, lastUsedAt: null, lastUsedIP: null };
    if (old) {
      old.hasSuccessor = true;
      if (overlapSeconds === 0) old.revokedAt = new Date(now).toISOString();
      else old.expiresAt = new Date(Math.min(Date.parse(old.expiresAt), now + overlapSeconds * 1000)).toISOString();
    }
    account.credentials.unshift(credential);
    const token = "swr_sa_" + randomUUID().replaceAll("-", "") + randomUUID().replaceAll("-", "").slice(0, 11);
    sendJson(res, 201, { credential, token }); return;
  }
  const grantSubjects = /^\/api\/orgs\/([^/]+)\/package-grant-subjects$/.exec(requestURL.pathname);
  const packageGrants = /^\/api\/orgs\/([^/]+)\/packages\/([^/]+)\/([^/]+)\/grants(?:\/(member|team|service-account)\/([^/]+))?$/.exec(requestURL.pathname);
  if (grantSubjects || packageGrants) {
    res.setHeader("Cache-Control", "private, no-store");
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const orgID = (grantSubjects ?? packageGrants)[1];
    const org = organizationsForSession(sessionValue(req)).find(item => item.id === orgID && ["owner", "admin"].includes(item.role));
    if (!org) { sendJson(res, 404, { status: 404 }); return; }
    if (grantSubjects) {
      if (method !== "GET") { sendJson(res, 405, { status: 405 }); return; }
      sendJson(res, 200, packageGrantSubjects(req, orgID)); return;
    }
    const [, , scope, name, subjectType, subjectID] = packageGrants;
    if (scope !== org.claimedScope || name !== "kit") { sendJson(res, 404, { status: 404 }); return; }
    const stateKey = sessionValue(req) + ":" + orgID + ":" + scope + ":" + name;
    if (!packageGrantStates.has(stateKey)) packageGrantStates.set(stateKey, []);
    const grants = packageGrantStates.get(stateKey);
    if (method === "GET" && !subjectID) { sendJson(res, 200, grants); return; }
    if (!subjectID || !["PUT", "DELETE"].includes(method)) { sendJson(res, 405, { status: 405 }); return; }
    if (req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    const subject = packageGrantSubjects(req, orgID).find(item => item.subjectType === subjectType && item.subjectID === subjectID);
    if (!subject) { sendJson(res, 404, { status: 404 }); return; }
    const index = grants.findIndex(item => item.subjectType === subjectType && item.subjectID === subjectID);
    if (method === "DELETE") {
      if (index >= 0) grants.splice(index, 1);
      res.writeHead(204); res.end(); return;
    }
    const { permission } = await readJsonBody(req);
    if (subject.disabled || !["read", "publish", "admin"].includes(permission)) { sendJson(res, 422, { status: 422 }); return; }
    const grant = { id: index >= 0 ? grants[index].id : randomUUID(), subjectType, subjectID, permission };
    if (index >= 0) grants[index] = grant; else grants.push(grant);
    sendJson(res, 200, grant); return;
  }
  const integration = /^\/api\/orgs\/([^/]+)\/integrations\/jfrog(?:\/([^/]+)\/(config|sync))?$/.exec(url);
  if (integration && method === "GET") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, {}); return; }
    const org = organizationsForSession(sessionValue(req)).find(item => item.id === integration[1]);
    if (!org) { sendJson(res, 404, {}); return; }
    const row = { id: "00000000-0000-0000-0000-0000000000f3", organizationID: org.id, name: "Fixture Artifactory",
      baseURL: "https://artifactory.example.invalid/artifactory/api/swift/swift-virtual", repositoryKey: "swift-virtual",
      storeType: "virtual", authReference: { kind: "environmentVariable", identifier: "FIXTURE_ARTIFACTORY_TOKEN" } };
    if (!integration[2]) { sendJson(res, 200, [row]); return; }
    if (integration[2] !== row.id) { sendJson(res, 404, {}); return; }
    sendJson(res, 200, integration[3] === "sync" ? { state: "idle" } : {
      registries: JSON.stringify({ registries: { "[default]": { url: row.baseURL } }, version: 1 }, null, 2),
      credentialHint: "Synthetic hint that the screen must not show",
    }); return;
  }
  const observation = /^\/api\/orgs\/([^/]+)\/(analytics|security|notifications|webhooks)(?:\/([^/?]+)(?:\/(test|deliveries))?)?(?:\?.*)?$/.exec(url);
  if (observation) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    if (observation[1] !== ME.memberships[0].organizationID) { sendJson(res, 404, { status: 404 }); return; }
    if (!["GET", "HEAD"].includes(method) && req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    const state = observationState(req, observation[1]), screen = observation[2], id = observation[3], action = observation[4];
    if (screen === "analytics" && method === "GET") {
      sendJson(res, 200, { days: Array.from({ length: 30 }, (_, i) => ({ date: `2026-10-${String(i + 1).padStart(2, "0")}`, downloads: 3 + i % 9, bytes: (3 + i % 9) * 1024 })), top: [{ scope: "acme", name: "kit", version: "1.0.0", downloads: 210, bytes: 215040 }] }); return;
    }
    if (screen === "security" && method === "GET") {
      sendJson(res, 200, { audit: [{ id: "audit-observe", action: "package.publish", subject: "acme/kit@1.0.0", createdAt: "2026-11-03T00:00:00Z" }], activeSessions: 2, tokens: [{ id: "token-observe", name: "CI mirror", scopes: ["mirror:admin"], expiresAt: "2026-11-08T00:00:00Z" }], releaseCount: 3, unsignedReleaseCount: 1, unsignedReleaseRatio: 1/3,
        vulnerabilities: [{ releaseID: "release-observe", package: "acme.kit", version: "1.0.0", osvID: "GHSA-fixture", summary: "Fixture dependency advisory", severity: "CVSS_V3: CVSS:3.1/AV:N/AC:L/PR:N/UI:N/S:U/C:H/I:H/A:H", fetchedAt: "2026-11-03T00:00:00Z" }], scans: [{ releaseID: "release-no-deps", status: "no_dependency_information", fetchedAt: "2026-11-03T00:00:00Z" }] }); return;
    }
    if (screen === "notifications") {
      if (method === "PUT") state.preferences = (await readJsonBody(req)).preferences;
      sendJson(res, 200, state.preferences); return;
    }
    if (screen === "webhooks") {
      if (method === "GET" && !id) { sendJson(res, 200, state.hooks); return; }
      if (method === "POST" && !id) {
        const input = await readJsonBody(req);
        if (!input.url?.startsWith("https://")) { sendJson(res, 422, { status: 422 }); return; }
        const hook = { id: randomUUID(), ...input, enabled: true, failureCount: 0 };
        state.hooks.push(hook);
        sendJson(res, 201, { ...hook, secret: "Zml4dHVyZS1vbmx5LXdlYmhvb2stc2VjcmV0LTAwMDE=" }); return;
      }
      const hook = state.hooks.find(item => item.id === id);
      if (!hook) { sendJson(res, 404, { status: 404 }); return; }
      if (action === "test" && method === "POST") { state.deliveries.push({ id: randomUUID(), event: "release.published", status: "pending", attempts: 0 }); res.writeHead(202); res.end(); return; }
      if (action === "deliveries" && method === "GET") { sendJson(res, 200, state.deliveries); return; }
      if (method === "PATCH") { Object.assign(hook, await readJsonBody(req)); sendJson(res, 200, hook); return; }
      if (method === "DELETE") { state.hooks = state.hooks.filter(item => item.id !== id); res.writeHead(204); res.end(); return; }
    }
    sendJson(res, 405, { status: 405 }); return;
  }
  if (method === "GET" && url === "/api/auth/capabilities") {
    sendJson(res, 200, { passwordReset: false, emailVerification: false }, { "Cache-Control": "no-store" });
    return;
  }
  if (method === "GET" && url === "/api/auth/social/providers") {
    sendJson(res, 200, { providers: [] }, { "Cache-Control": "private, no-store", "Referrer-Policy": "no-referrer" }); return;
  }
  if (["GET", "HEAD"].includes(method) && (url.startsWith("/acme/") || /^\/search(?:\/catalog)?(?:\?|$)/.test(url))) {
    if (req.headers.cookie || req.headers.authorization) {
      sendJson(res, 500, { status: 500, title: "Public registry credential leak" });
      return;
    }
    const reply = registryFixture(url);
    res.writeHead(reply.status, reply.headers);
    res.end(method === "HEAD" ? undefined : typeof reply.body === "string" ? reply.body : JSON.stringify(reply.body));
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

  if (method === "GET" && /^\/api\/sso\/[a-z0-9-]+\/start$/.test(url)) {
    res.writeHead(200, { "Content-Type": "text/plain" }); res.end("SSO IdP fixture"); return;
  }
  if (/^\/api\/orgs\/00000000-0000-0000-0000-0000000000a1\/sso$/.test(url)) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    // CSRF 쿠키는 새로고침마다 바뀌므로 세션 쿠키 값으로 상태를 구분한다.
    const key = (req.headers.cookie ?? "").match(/swr_session=([^;]+)/)?.[1] ?? "";
    const current = ssoStates.get(key) ?? { protocol: "oidc", enabled: false, enforced: false, issuer: "", client_id: "", discovery_url: "", allowed_domains: [], verified_domain: null, has_client_secret: false };
    if (method === "PUT") {
      const body = await readJsonBody(req);
      if (body.protocol !== "oidc") { sendJson(res, 422, { status: 422 }); return; }
      if (key.startsWith("e2e-account-team-sso-unprepared-") && body.enabled && body.enforced) {
        sendJson(res, 409, { type: "https://swiftregistry.io/problems/sso-emergency-preparation-required", status: 409 }); return;
      }
      const { client_secret, ...safe } = body;
      const next = { ...current, ...safe, verified_domain: current.verified_domain, has_client_secret: client_secret === undefined ? current.has_client_secret : !!client_secret };
      ssoStates.set(key, next); sendJson(res, 200, next); return;
    }
    sendJson(res, 200, current); return;
  }

  // Per-session fixtures keep account/team tests independent when Playwright runs in parallel.
  const fixtureID = (req.headers.cookie ?? "").match(/swr_session=(e2e-account-team-[a-zA-Z0-9-]+)/)?.[1];
  const state = fixtureID ? accountStates.get(fixtureID) ?? { invitations: [], totpEnabled: false, passkeys: [], emailVerified: !fixtureID.includes("unverified") } : null;
  if (fixtureID && state) accountStates.set(fixtureID, state);
  if (url === "/api/auth/email-verification/confirm" && method === "POST" && state) {
    const body = await readJsonBody(req);
    if (body.token !== "fixture-verification") { sendJson(res, 400, { status: 400 }); return; }
    state.emailVerified = true; res.writeHead(204); res.end(); return;
  }
  if (url === "/api/auth/login/totp" && method === "POST") {
    const body = await readJsonBody(req);
    const pendingToken = (req.headers.cookie ?? "").match(/swr_2fa=([a-zA-Z0-9-]+)/)?.[1];
    const pending = pendingLogins.get(pendingToken);
    if (!pending || pending.expiresAt <= Date.now() || pending.lockedUntil > Date.now()) { sendJson(res, 401, { status: 401 }); return; }
    if (body.code !== "123456" && body.recoveryCode !== "fixture-recovery") {
      pending.failedAttempts++;
      if (pending.failedAttempts >= 5) pending.lockedUntil = Date.now() + 15 * 60 * 1000;
      sendJson(res, 401, { status: 401 }); return;
    }
    pendingLogins.delete(pendingToken);
    sendJson(res, 200, ME, { "Set-Cookie": [`swr_session=e2e-account-team-totp-login; Path=/; HttpOnly; SameSite=Lax`, "swr_2fa=; Path=/; HttpOnly; Max-Age=0"] }); return;
  }
  if (url === "/api/auth/passkey/options" && method === "POST") {
    sendJson(res, 200, { challenge: "Y2hhbGxlbmdl", rpId: "127.0.0.1", timeout: 300000, userVerification: "required" }); return;
  }
  if (url === "/api/auth/passkey" && method === "POST") { sendJson(res, 401, { status: 401 }); return; }
  if (url === "/api/invitations/accept" && method === "POST") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const body = await readJsonBody(req);
    const acceptanceKey = fixtureID ?? "default-fixture";
    if (body.token !== "fixture-invitation" || acceptedInvitations.has(acceptanceKey)) { sendJson(res, 404, { status: 404 }); return; }
    if (state && !state.emailVerified) { sendJson(res, 403, { status: 403, detail: "이메일 인증이 필요합니다" }); return; }
    acceptedInvitations.add(acceptanceKey);
    res.writeHead(204); res.end(); return;
  }
  const invitations = url.match(/^\/api\/orgs\/([^/]+)\/invitations(?:\/([^/]+))?$/);
  if (invitations) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    if (invitations[1] !== ME.memberships[0].organizationID) { sendJson(res, 404, { status: 404 }); return; }
    if (method === "GET" && !invitations[2] && !state) {
      sendJson(res, 200, [{ id: "00000000-0000-0000-0000-0000000000d1", email: "synthetic-invite@example.com", role: "member", expiresAt: "2027-01-01T00:00:00Z" }]); return;
    }
    if (!state) { sendJson(res, 401, { status: 401 }); return; }
    if (method === "GET") { sendJson(res, 200, state.invitations); return; }
    if (method === "POST") {
      const body = await readJsonBody(req);
      if (!["member", "admin"].includes(body.role)) { sendJson(res, 422, { status: 422 }); return; }
      const invitation = { id: randomUUID(), email: body.email, role: body.role, expiresAt: "2026-11-10T00:00:00Z" };
      state.invitations = [...state.invitations.filter(item => item.email !== body.email), invitation];
      sendJson(res, 201, { invitation, delivered: true }); return;
    }
    if (method === "DELETE") { state.invitations = state.invitations.filter(item => item.id !== invitations[2]); res.writeHead(204); res.end(); return; }
  }
  // Synthetic Team state is isolated by both session and organization; real authorization is tested in PostgreSQL.
  const teamRoute = /^\/api\/orgs\/([^/]+)\/teams(?:\/([^/]+)(?:\/members(?:\/([^/]+))?)?)?$/.exec(requestURL.pathname);
  if (teamRoute) {
    res.setHeader("Cache-Control", "private, no-store"); res.setHeader("Vary", "Cookie, Authorization");
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const session = sessionValue(req), org = organizationsForSession(session).find(item => item.id === teamRoute[1] && item.role === "owner");
    if (!org) { sendJson(res, 404, { status: 404 }); return; }
    const key = session + ":" + org.id, teams = teamStates.get(key) ?? [];
    teamStates.set(key, teams);
    const teamID = teamRoute[2], membershipID = teamRoute[3];
    const summary = ({ id, name, createdAt }) => ({ id, name, createdAt });
    const validName = name => typeof name === "string" && name === name.trim() && [...name].length > 0 && [...name].length <= 100 && !/[\p{Cc}\p{Zl}\p{Zp}]/u.test(name);
    if (!teamID) {
      if (method === "GET") { sendJson(res, 200, teams.map(summary)); return; }
      if (method === "POST") {
        const { name } = await readJsonBody(req);
        if (!validName(name)) { sendJson(res, 422, { status: 422 }); return; }
        if (teams.some(team => team.name === name)) { sendJson(res, 409, { status: 409 }); return; }
        const team = { id: randomUUID(), name, createdAt: "2026-11-01T00:00:00Z", members: [] };
        teams.push(team); sendJson(res, 201, summary(team)); return;
      }
    } else {
      const team = teams.find(item => item.id === teamID);
      if (!team) { sendJson(res, 404, { status: 404 }); return; }
      if (requestURL.pathname.endsWith("/members") || membershipID) {
        if (method === "GET" && !membershipID) { sendJson(res, 200, team.members); return; }
        if (method === "POST" && !membershipID) {
          const { userID } = await readJsonBody(req), member = teamMemberFixtures(req).find(item => item.userID === userID);
          if (!member) { sendJson(res, 404, { status: 404 }); return; }
          if (!team.members.some(item => item.userID === userID)) team.members.push({ ...member, membershipID: randomUUID() });
          res.writeHead(204); res.end(); return;
        }
        if (method === "DELETE" && membershipID) {
          const index = team.members.findIndex(item => item.membershipID === membershipID);
          if (index < 0) { sendJson(res, 404, { status: 404 }); return; }
          team.members.splice(index, 1); res.writeHead(204); res.end(); return;
        }
      } else if (method === "PATCH") {
        const { name } = await readJsonBody(req);
        if (!validName(name)) { sendJson(res, 422, { status: 422 }); return; }
        if (teams.some(item => item.id !== team.id && item.name === name)) { sendJson(res, 409, { status: 409 }); return; }
        team.name = name; sendJson(res, 200, summary(team)); return;
      } else if (method === "DELETE") {
        teams.splice(teams.indexOf(team), 1); res.writeHead(204); res.end(); return;
      }
    }
    sendJson(res, 405, { status: 405 }); return;
  }
  if (/^\/api\/orgs\/[^/]+\/members$/.test(url) && method === "GET") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    sendJson(res, 200, teamMemberFixtures(req)); return;
  }
  if (/^\/api\/orgs\/[^/]+$/.test(url) && ["PATCH", "DELETE"].includes(method)) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    await readJsonBody(req); res.writeHead(204); res.end(); return;
  }
  if (url.startsWith("/api/account")) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const subject = req.headers["x-account-user-id"];
    const subjectCount = req.rawHeaders.filter((value, index) => index % 2 === 0 && value.toLowerCase() === "x-account-user-id").length;
    if (subject !== undefined || !["GET", "HEAD", "OPTIONS"].includes(method)) {
      if (subjectCount !== 1 || typeof subject !== "string" || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(subject) || subject.toLowerCase() !== ME.user.id.toLowerCase()) {
        sendJson(res, 401, { status: 401 }); return;
      }
    }
    if (url === "/api/account" && method === "GET" && !state) {
      sendJson(res, 200, accountSnapshot(null), { "Cache-Control": "private, no-store" }); return;
    }
    if (!state) { sendJson(res, 401, { status: 401 }); return; }
    if (url === "/api/account" && method === "GET") { sendJson(res, 200, accountSnapshot(state), { "Cache-Control": "private, no-store" }); return; }
    const body = method === "GET" ? {} : await readJsonBody(req);
    if (["/api/account/totp/setup", "/api/account/totp/confirm"].includes(url) && method === "POST" && body.currentPassword !== "current-password-fixture") {
      sendJson(res, 401, { status: 401 }); return;
    }
    if (url === "/api/account/totp/setup") { sendJson(res, 200, { otpauthURI: "otpauth://totp/Swift%20Registry:dev@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Swift%20Registry" }); return; }
    if (url === "/api/account/totp/confirm") {
      if (body.code !== "123456") { sendJson(res, 401, { status: 401 }); return; }
      state.totpEnabled = true;
      sendJson(res, 200, { recoveryCodes: Array.from({ length: 10 }, (_, i) => `fixture-recovery-${i}`) }, { "Set-Cookie": "swr_session=; Path=/; HttpOnly; Max-Age=0" }); return;
    }
    if (url === "/api/account/totp" && method === "DELETE") { state.totpEnabled = false; }
    if (url === "/api/account/passkeys/options") {
      if (!body.id || body.kind !== "registerPasskey") { sendJson(res, 400, { status: 400 }); return; }
      sendJson(res, 403, { status: 403, title: "A native action proof is required; this UI fixture does not issue one" }); return;
    }
    if (url === "/api/account/passkeys" && method === "POST") {
      sendJson(res, body.intentID ? 403 : 400, { status: body.intentID ? 403 : 400 }); return;
    }
    if (url.startsWith("/api/account/reauth/")) { sendJson(res, 403, { status: 403 }); return; }
    if (url === "/api/account/password" || url.startsWith("/api/account/passkeys/") || url.startsWith("/api/account/connections/")) {
      sendJson(res, 403, { status: 403, title: "Credential writes require the native fixture" }); return;
    }
    res.writeHead(204); res.end(); return;
  }

  const billingMatch = /^\/api\/orgs\/([^/]+)\/billing(?:\/(.*))?$/.exec(requestURL.pathname);
  if (billingMatch) {
    const headers = { "Cache-Control": "private, no-store" };
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }, headers); return; }
    const organization = organizationsForSession(sessionValue(req)).find(org => org.id.toLowerCase() === billingMatch[1].toLowerCase() && org.role === "owner");
    if (!organization) { sendJson(res, 404, { status: 404 }, headers); return; }
    const action = billingMatch[2] ?? "";
    if (method === "POST" && req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }, headers); return; }
    const key = sessionValue(req) + ":" + organization.id;
    if (!billingStates.has(key)) billingStates.set(key, {
      snapshot: { tier: "pro", status: "active", currentPeriodStart: "2026-11-01T00:00:00Z", currentPeriodEnd: "2026-12-01T00:00:00Z",
        storageBytes: 2500000000, transferBytes: 101000000000, storageLimitBytes: 10000000000, transferLimitBytes: 100000000000, overageWon: 100 },
      customerKey: "synthetic-" + randomUUID(), quotes: new Map(),
      invoice: { id: randomUUID(), organizationID: organization.id, environment: "test", period: "2026-10", revision: 1,
        periodStart: "2026-10-01T00:00:00Z", periodEnd: "2026-11-01T00:00:00Z", transferBytes: 101000000000,
        includedBytes: 100000000000, ratePerGBWon: 100, previousAmountWon: 0, issuedAt: "2026-11-01T00:00:01Z",
        usageTransferBytes: 101000000000, firstUsageAt: "2026-10-02T09:00:00Z", lastUsageAt: "2026-10-30T10:00:00Z",
        amountWon: 100, collectedWon: 0, creditedWon: 0, balanceWon: 100, status: "open", reconciling: false, settlementMode: "confirmation_required" },
    });
    const state = billingStates.get(key), reply = body => sendJson(res, 200, body, headers);
    if (method === "GET" && !action) { reply(state.snapshot); return; }
    if (method === "GET" && action === "payments") {
      reply([{ periodStart: "2026-11-01T00:00:00Z", periodEnd: "2026-12-01T00:00:00Z", amountWon: 9900, status: "pending" },
        { periodStart: "2026-10-01T00:00:00Z", periodEnd: "2026-11-01T00:00:00Z", amountWon: 9900, status: "paid" }]); return;
    }
    if (method === "GET" && action === "invoices") {
      const page = Number(requestURL.searchParams.get("page") ?? 1), perPage = Number(requestURL.searchParams.get("perPage") ?? 24);
      if (!Number.isInteger(page) || page < 1 || !Number.isInteger(perPage) || perPage < 1 || perPage > 100) { sendJson(res, 400, { status: 400 }, headers); return; }
      reply({ items: page === 1 ? [state.invoice] : [], page, perPage, hasMore: false }); return;
    }
    const invoice = /^invoices\/([^/]+)(\/prepare)?$/.exec(action);
    if (invoice && invoice[1].toLowerCase() !== state.invoice.id.toLowerCase()) { sendJson(res, 404, { status: 404 }, headers); return; }
    if (method === "GET" && invoice && !invoice[2]) { reply(state.invoice); return; }
    const status = /^confirmations\/([^/]+)$/.exec(action);
    if (method === "GET" && status) {
      const entry = state.quotes.get(status[1].toLowerCase());
      if (!entry) { sendJson(res, 404, { status: 404 }, headers); return; }
      reply(entry.result ?? entry.quote); return;
    }
    if (method !== "POST") { sendJson(res, 405, { status: 405 }, headers); return; }
    const body = await readJsonBody(req).catch(() => null);
    if (!body || typeof body !== "object" || Array.isArray(body)) { sendJson(res, 400, { status: 400 }, headers); return; }
    if (action === "customer-key") { reply({ customerKey: state.customerKey }); return; }
    if (action === "cancel") { state.snapshot.status = "canceled"; reply(state.snapshot); return; }
    if (action === "prepare" || (invoice && invoice[2])) {
      if (body.authKey !== "synthetic-auth-key" || body.customerKey !== state.customerKey) { sendJson(res, 400, { status: 400 }, headers); return; }
      if (invoice && state.invoice.balanceWon === 0) { sendJson(res, 409, { status: 409 }, headers); return; }
      const confirmationID = randomUUID(), purpose = invoice ? "usage" : state.snapshot.status === "canceled" ? "resume" : "start";
      const quote = { confirmationID, organizationID: organization.id, organizationName: organization.name, purpose, tier: "pro",
        amountWon: purpose === "usage" ? 100 : purpose === "resume" ? 0 : 9900, paymentMethod: "CARD •••• 1234",
        currentPeriodStart: invoice ? state.invoice.periodStart : state.snapshot.currentPeriodStart,
        currentPeriodEnd: invoice ? state.invoice.periodEnd : state.snapshot.currentPeriodEnd, expiresAt: new Date(Date.now() + 300000).toISOString(),
        ...(invoice ? { invoiceID: state.invoice.id, invoiceRevision: state.invoice.revision, firstUsageAt: state.invoice.firstUsageAt, lastUsageAt: state.invoice.lastUsageAt, usageTransferBytes: state.invoice.usageTransferBytes } : {}) };
      state.quotes.set(confirmationID, { quote }); reply(quote); return;
    }
    if (action === "confirm") {
      const entry = typeof body.confirmationID === "string" && state.quotes.get(body.confirmationID.toLowerCase());
      if (!entry) { sendJson(res, 404, { status: 404 }, headers); return; }
      if (!entry.result) {
        if (entry.quote.purpose === "usage" && sessionValue(req).endsWith("-pending")) {
          state.invoice.reconciling = true; state.invoice.settlementMode = "processing";
          entry.result = { state: "processing", confirmationID: entry.quote.confirmationID };
        } else if (entry.quote.purpose === "usage") {
          Object.assign(state.invoice, { collectedWon: 100, balanceWon: 0, status: "paid", settlementMode: "settled" });
          entry.result = { ...state.invoice };
        } else {
          state.snapshot.status = "active"; entry.result = { ...state.snapshot };
        }
      }
      reply(entry.result); return;
    }
    sendJson(res, 405, { status: 405 }, headers); return;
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
    if (body.email === "totp@example.com") {
      const previousToken = (req.headers.cookie ?? "").match(/swr_2fa=([a-zA-Z0-9-]+)/)?.[1];
      const pending = pendingLogins.get(previousToken) ?? { failedAttempts: 0, lockedUntil: 0 };
      if (pending.lockedUntil && pending.lockedUntil <= Date.now()) { pending.failedAttempts = 0; pending.lockedUntil = 0; }
      pending.expiresAt = Date.now() + 300000;
      const token = randomUUID();
      pendingLogins.delete(previousToken); pendingLogins.set(token, pending);
      sendJson(res, 202, { requiresTOTP: true }, { "Set-Cookie": `swr_2fa=${token}; Path=/; HttpOnly; SameSite=Lax` }); return;
    }
    if (body.email === "wrong@example.com") {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
      return;
    }
    const session = `${FAKE_SESSION_VALUE}${body.email === "signing@example.com" ? "-signing" : ""}`;
    createdOrganizations.delete(session);
    sendJson(res, 200, meForSession(session), {
      "Set-Cookie": `${SESSION_COOKIE}=${session}; Path=/; HttpOnly; SameSite=Lax`,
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
      sendJson(res, 200, meForSession(sessionValue(req)));
    } else {
      sendJson(res, 401, { type: "about:blank", title: "Unauthorized", status: 401 });
    }
    return;
  }

  if (method === "GET" && url === "/api/orgs") {
    if (hasSessionCookie(req)) {
      sendJson(res, 200, organizationsForSession(sessionValue(req)).map(({ id, name, slug, role }) => ({ id, name, slug, role })));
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
    const organization = {
      id: "00000000-0000-0000-0000-0000000000a1",
      name: body.name ?? "",
      slug: body.slug ?? "",
      role: "owner",
      claimedScope: body.claimScope ? body.slug : null,
      createdAt: "2026-07-14T00:00:00Z",
    };
    createdOrganizations.set(sessionValue(req), organization);
    sendJson(res, 201, organization);
    return;
  }

  const packageBootstrap = /^\/api\/orgs\/([^/]+)\/packages$/.exec(requestURL.pathname);
  if (packageBootstrap && method === "POST") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const org = organizationsForSession(sessionValue(req)).find(item => item.id === packageBootstrap[1] && ["owner", "admin"].includes(item.role));
    if (!org) { sendJson(res, 404, { status: 404 }); return; }
    if (req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    const body = await readJsonBody(req).catch(() => ({}));
    const scope = typeof body.scope === "string" ? body.scope.toLowerCase() : "";
    const name = typeof body.name === "string" ? body.name.toLowerCase() : "";
    if (scope !== org.claimedScope || !/^[a-z0-9](?:[-_]?[a-z0-9])*$/.test(name) || name.length > 100 || !["public", "private"].includes(body.visibility)) {
      sendJson(res, 422, { status: 422 }); return;
    }
    // Synthetic stateful wire fixture; real scope, quota and grant enforcement is tested against PostgreSQL.
    const key = sessionValue(req) + ":" + org.id;
    const packages = createdPackages.get(key) ?? [];
    if (packages.some(pkg => pkg.scope === scope && pkg.name === name)) { sendJson(res, 409, { status: 409 }); return; }
    const pkg = { id: randomUUID(), scope, name, visibility: body.visibility };
    packages.push({ ...pkg, versionCount: 0, latestVersion: null, signed: false });
    createdPackages.set(key, packages);
    sendJson(res, 201, pkg, { "Cache-Control": "private, no-store" }); return;
  }

  // Wire effect only; PostgreSQL tests prove who may change a role and the last-owner rule.
  const memberRole = /^\/api\/orgs\/([^/]+)\/members\/([^/]+)$/.exec(requestURL.pathname);
  if (memberRole && method === "PATCH" && sessionValue(req).startsWith("e2e-organization-roles-demotion-")) {
    const organizations = organizationsForSession(sessionValue(req));
    if (memberRole[1] !== organizations[0].id || memberRole[2] !== ME.user.id) { sendJson(res, 404, { status: 404 }); return; }
    const { role } = await readJsonBody(req);
    roleMatrixSessions.set(sessionValue(req), [{ ...organizations[0], role }]);
    sendJson(res, 200, { userID: ME.user.id, role }); return;
  }

  const mirrors = /^\/api\/orgs\/([^/]+)\/mirrors$/.exec(requestURL.pathname);
  if (mirrors && method === "GET") {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const organization = organizationsForSession(sessionValue(req)).find(org => org.id === mirrors[1]);
    if (!organization) { sendJson(res, 404, { status: 404 }); return; }
    sendJson(res, 200, [
      { id: "00000000-0000-0000-0000-0000000000f1", organizationID: organization.id, name: "Internal Git", kind: "git", upstreamURL: "https://git.example.invalid/mirrors/swift-package-dependencies", createdAt: "2026-11-01T00:00:00Z" },
      { id: "00000000-0000-0000-0000-0000000000f2", organizationID: organization.id, name: "Internal registry", kind: "registry", upstreamURL: "https://registry.example.invalid/swift", createdAt: "2026-11-01T00:00:00Z" },
    ]); return;
  }

  const s5b = /^\/api\/orgs\/[^/]+\/(packages|signing)(?:\/.*)?$/.test(url);
  if (s5b) {
    if (!hasSessionCookie(req)) { sendJson(res, 401, { status: 401 }); return; }
    const state = packageSigningState(req);
    if (!["GET", "HEAD"].includes(method) && req.headers["x-csrf-token"] !== CSRF_TOKEN) { sendJson(res, 403, { status: 403 }); return; }
    // The first render runs on the server, before the browser routes in signing.spec.ts.
    if (method === "GET" && sessionValue(req) === FAKE_SESSION_VALUE + "-signing") {
      if (url.endsWith("/signing/certificates")) {
        sendJson(res, 200, [{ ...signingCertificate(state), id: "c1", subject: "Acme signing", issuer: "Acme CA",
          fingerprint: "cert-sha256", publicKeyFingerprint: "key-sha256" }]); return;
      }
      if (url.endsWith("/signing/certificate-requests")) {
        sendJson(res, 200, [{ id: "request1", certificateID: "c1", fingerprint: "cert-sha256", publicKeyFingerprint: "key-sha256",
          status: "pending", certificateStatus: "blocked", createdAt: "2026-10-27T00:00:00Z" }]); return;
      }
    }
    if (method === "GET" && sessionValue(req).startsWith("e2e-packages-signing-foundation-575-")) {
      if (url.endsWith("/packages/acme/kit/releases/1.0.0/signature")) {
        sendJson(res, 200, sessionValue(req).endsWith("-unsigned")
          ? { ...signature, publisherSignature: { present: false, format: null } } : signature); return;
      }
      if (url.endsWith("/packages/acme/kit/releases/1.0.0/provenance")) {
        sendJson(res, 200, inventory); return;
      }
    }
    if (method === "GET" && url.endsWith("/packages/acme/kit/releases/1.0.0/signature")) {
      sendJson(res, 200, { publisherSignature: { present: true, signerSubject: "acme package signing",
        signerFingerprint: "a".repeat(64) }, registryAttestation: { present: false } }); return;
    }
    if (method === "GET" && url.endsWith("/packages/acme/kit/releases/1.0.0/provenance")) {
      sendJson(res, 200, { entries: [], publishAuthorization: "registryToken" }); return;
    }
    if (method === "GET" && /\/packages$/.test(url)) {
      const session = sessionValue(req);
      if (roleMatrixSessions.has(session)) {
        const orgID = /^\/api\/orgs\/([^/]+)\/packages$/.exec(requestURL.pathname)?.[1];
        const org = roleMatrixSessions.get(session).find(item => item.id === orgID);
        if (!org) { sendJson(res, 404, { status: 404 }); return; }
        sendJson(res, 200, [{ id: org.id, scope: org.claimedScope, name: "fixture-kit", visibility: "private",
          versionCount: 1, latestVersion: "1.0.0", signed: false }]); return;
      }
      const seeded = sessionValue(req).startsWith("e2e-packages-signing-") || sessionValue(req).startsWith("e2e-observe-integrate-") ||
        sessionValue(req).startsWith("e2e-account-team-tokens-") || sessionValue(req).startsWith("e2e-account-team-service-");
      const orgID = /^\/api\/orgs\/([^/]+)\/packages$/.exec(requestURL.pathname)?.[1];
      const created = createdPackages.get(sessionValue(req) + ":" + orgID) ?? [];
      sendJson(res, 200, [...(seeded ? [{ id: TOKEN_PACKAGE_ID, scope: "acme", name: "kit", visibility: state.visibility,
        versionCount: 1, latestVersion: "1.0.0", signed: true }] : []), ...created]); return;
    }
    if (/\/packages\/acme\/kit(?:\/visibility)?$/.test(url)) {
      if (method === "PATCH") {
        const body = await readJsonBody(req);
        if (body.confirmName !== "acme.kit" || !["public", "private"].includes(body.visibility)) { sendJson(res, 422, { status: 422 }); return; }
        state.visibility = body.visibility;
      }
      sendJson(res, 200, { scope: "acme", name: "kit", visibility: state.visibility, versions: [{ version: "1.0.0", isYanked: false, signed: true }] }); return;
    }
    if (method === "POST" && /\/signing\/csr$/.test(url)) {
      const body = await readJsonBody(req);
      if (!body.csrPEM?.includes("BEGIN CERTIFICATE REQUEST") || body.csrPEM.includes("PRIVATE KEY")) { sendJson(res, 422, { status: 422 }); return; }
      state.issued = true;
      sendJson(res, 201, { id: "ca-request", certificateID: "ca-pending", status: "pending", certificateStatus: "blocked" }); return;
    }
    if (/\/signing\/certificates\/ca-cert\/revoke$/.test(url) && method === "POST") {
      const body = await readJsonBody(req);
      if (!body.reason?.trim()) { sendJson(res, 422, { status: 422 }); return; }
      state.revoked = true; res.writeHead(204); res.end(); return;
    }
    if (/\/signing\/certificates(?:\/ca-cert)?$/.test(url) && method === "GET") {
      sendJson(res, 200, url.endsWith("/ca-cert") ? signingCertificate(state) : [signingCertificate(state)]); return;
    }
    if (/\/signing\/certificate-requests$/.test(url) && method === "GET") {
      sendJson(res, 200, state.issued ? [{ id: "ca-request", certificateID: "ca-pending", fingerprint: "c".repeat(64), publicKeyFingerprint: "d".repeat(64), status: "pending", certificateStatus: "blocked", createdAt: "2026-11-03T00:00:00Z" }] : []); return;
    }
    if (/\/signing\/trust-roots\/registry-ca$/.test(url) && method === "POST") {
      state.trusted = true; sendJson(res, 201, []); return;
    }
    if (/\/signing\/trust-roots$/.test(url) && method === "GET") { sendJson(res, 200, []); return; }
  }

  sendJson(res, 404, { type: "about:blank", title: "Not Found", status: 404 });
});

server.listen(PORT, "127.0.0.1", () => {
  console.log(`[e2e mock api] listening on http://127.0.0.1:${PORT}`);
});
