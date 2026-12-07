import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";
import type { ToolName } from "../src/contracts.js";
import { createServer, type ToolHandler } from "../src/server.js";
import { importRequest, packageInfo, type Fetcher } from "../src/tools/api.js";
import { analyzeGraph, signingDoctor, type CLIResult } from "../src/tools/cli.js";

async function call(handlers: Partial<Record<ToolName, ToolHandler>>, name: ToolName, input: Record<string, unknown>) {
  const [clientSide, serverSide] = InMemoryTransport.createLinkedPair();
  await createServer(handlers).connect(serverSide);
  const client = new Client({ name: "test", version: "0" });
  await client.connect(clientSide);
  const result = await client.callTool({ name, arguments: input });
  return { failed: result.isError === true, output: result.structuredContent as Record<string, any> | undefined, text: JSON.stringify(result.content) };
}

const environment = { REGISTRY_BASE_URL: "https://registry.example.com/", SWIFTREGISTRY_TOKEN: "s3cret-token" };
const respond = (status: number, body: unknown, seen?: { url?: string; headers?: Record<string, string>; redirect?: string }): Fetcher =>
  async (url, init) => {
    if (seen) Object.assign(seen, { url, headers: init.headers, redirect: init.redirect });
    return new Response(JSON.stringify(body), { status });
  };

test("package-info accepts old and canonical-identity release-list metadata", async () => {
  for (const metadata of [{}, { id: "mona.linkedlist" }]) {
    const result = await call({ "package-info": packageInfo(respond(200, { releases: {}, metadata }), environment) },
      "package-info", { scope: "mona", name: "LinkedList" });
    assert.equal(result.failed, false);
    assert.deepEqual(result.output, { scope: "mona", name: "LinkedList", versions: [] });
  }
  const mismatch = await call({ "package-info": packageInfo(respond(200, { releases: {}, metadata: { id: "other.linkedlist" } }), environment) },
    "package-info", { scope: "mona", name: "LinkedList" });
  assert.equal(mismatch.failed, true);
  assert.match(mismatch.text, /different package/);
});

test("package-info 는 버전 목록과 릴리스 하나를 조회하고 토큰을 헤더로만 보낸다", async () => {
  const seen: { url?: string; headers?: Record<string, string>; redirect?: string } = {};
  const list = await call({ "package-info": packageInfo(respond(200, { releases: { "1.1.0": { url: "https://registry.example.com/mona/LinkedList/1.1.0" }, "1.0.0": { url: "https://registry.example.com/mona/LinkedList/1.0.0", problem: { status: 410, title: "Gone" } } } }, seen), environment) },
    "package-info", { scope: "mona", name: "LinkedList" });
  // 회수된 릴리스(problem)는 받을 수 없으므로 뺀다.
  assert.deepEqual(list.output, { scope: "mona", name: "LinkedList", versions: ["1.1.0"] });
  assert.equal(seen.url, "https://registry.example.com/mona/LinkedList");
  assert.equal(seen.headers?.Authorization, "Bearer s3cret-token");
  assert.equal(seen.headers?.Accept, "application/vnd.swift.registry.v1+json");
  // 리다이렉트를 따라가지 않는다 — 토큰이 다른 호스트로 가지 않게.
  assert.equal(seen.redirect, "error");
  assert.ok(!list.text.includes("s3cret-token"));

  const metadata = { id: "mona.linkedlist", version: "1.1.0", publishedAt: "2026-01-01T00:00:00Z", metadata: {},
    resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: { signatureBase64Encoded: "AAAA", signatureFormat: "cms-1.0.0" } }] };
  const detail = await call({ "package-info": packageInfo(respond(200, metadata, seen), environment) }, "package-info", { scope: "mona", name: "LinkedList", version: "1.1.0+ios" });
  assert.deepEqual(detail.output, { scope: "mona", name: "LinkedList",
    release: { version: "1.1.0", publishedAt: "2026-01-01T00:00:00Z", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signed: true }] } });
  assert.equal(seen.url, "https://registry.example.com/mona/LinkedList/1.1.0%2Bios");
  // 버전에 전체 길이 제한은 없다(서버의 SemVer 파서에도 없다).
  const long = `1.1.0-${"a".repeat(300)}`;
  assert.equal((await call({ "package-info": packageInfo(respond(200, { ...metadata, version: long }), environment) }, "package-info", { scope: "mona", name: "LinkedList", version: long })).failed, false);
});

test("package-info requests the supply-chain summary only for an exact release", async () => {
  const seen: { url?: string; headers?: Record<string, string>; redirect?: string } = {};
  const input = { scope: "mona", name: "LinkedList", version: "1.1.0", includeSupplyChain: true };
  const metadata = { id: "mona.linkedlist", version: "1.1.0", metadata: {}, resources: [] };
  const policy = { decision: "warn", evaluatedAt: "2026-12-07T00:00:00Z", osvCoverage: "stale" };
  const evidence = { publishAuthorization: "trustedPublisher", provenanceVerified: true, sbomLinked: false, policyEvaluation: policy };
  const actual = await call({ "package-info": packageInfo(respond(200, {
    ...metadata, supplyChain: { ...evidence, rawDocument: "private", policyEvaluation: { ...policy, findings: ["private"] } },
  }, seen), environment) }, "package-info", input);
  assert.equal(seen.url, "https://registry.example.com/mona/LinkedList/1.1.0?include=supply-chain");
  assert.equal(seen.redirect, "error");
  assert.deepEqual((actual.output as {release: {supplyChain: unknown}}).release.supplyChain, evidence);
  const notice = (actual.output as {release: {supplyChainNotice: string}}).release.supplyChainNotice;
  assert.match(notice, /outdated data/);
  assert.match(notice, /at publication/);

  const older = await call({ "package-info": packageInfo(respond(200, metadata), environment) }, "package-info", input);
  assert.equal((older.output as {release: {supplyChain: unknown}}).release.supplyChain, null);
  const malformed = await call({ "package-info": packageInfo(respond(200, {
    ...metadata, supplyChain: { ...evidence, sbomLinked: "true" },
  }), environment) }, "package-info", input);
  assert.equal(malformed.failed, true);
  const noVersion = await call({ "package-info": packageInfo(respond(200, metadata), environment) },
    "package-info", { scope: input.scope, name: input.name, includeSupplyChain: true });
  assert.equal(noVersion.failed, true);
});

test("package-info 는 모양이 다른 릴리스 목록에서 버전을 지어내지 않는다", async () => {
  for (const releases of [[{ url: "x" }], "1.0.0", null, { latest: { url: "x" } }, { "1.0.0": null }, { "1.0.0": "x" }, { "1.0.0": { url: 1 } },
    // problem 은 status 와 title 이 있어야 한다 — 빈 표시만으로 릴리스를 목록에서 빼지 않는다.
    { "1.0.0": { url: "http://[" } }, { "1.0.0": { url: "https://%zz" } }, { "1.0.0": { url: "not a url" } },
    { "1.0.0": { url: "https://registry.example/%zz" } }, { "1.0.0": { url: "https://registry.example/a b" } }, { "1.0.0": { url: "https://registry.example\\evil" } },
    { "1.0.0": { problem: {} } }, { "1.0.0": { problem: { status: "410", title: "Gone" } } }]) {
    const result = await call({ "package-info": packageInfo(respond(200, { releases }), environment) }, "package-info", { scope: "mona", name: "LinkedList" });
    assert.equal(result.failed, true, JSON.stringify(releases));
  }
});

test("package-info 는 다른 패키지·릴리스의 응답을 성공으로 내보내지 않는다", async () => {
  const input = { scope: "mona", name: "LinkedList", version: "1.1.0" };
  const kelvin = await call({ "package-info": packageInfo(respond(200, { id: "\u212A.LinkedList", version: "1.1.0", resources: [], metadata: {} }), environment) }, "package-info", { ...input, scope: "K" });
  assert.equal(kelvin.failed, true);
  for (const body of [{ id: "other.LinkedList", version: "1.1.0", resources: [], metadata: {} }, { id: "mona.Other", version: "1.1.0", resources: [], metadata: {} }, { id: "mona.LinkedList", version: "2.0.0", resources: [], metadata: {} }, { version: "1.1.0", resources: [], metadata: {} },
    // 자원 목록이 없거나 모양이 다른 응답도 «자원이 없는 릴리스»로 내보내지 않는다.
    { id: "mona.LinkedList", version: "1.1.0", metadata: {} }, { id: "mona.LinkedList", version: "1.1.0", resources: "none", metadata: {} }, { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive" }], metadata: {} },
    // 체크섬은 소문자 SHA-256(64자)이어야 하고, 시각은 RFC 3339 여야 한다.
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a" }], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "A".repeat(64) }], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", publishedAt: "yesterday", resources: [], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", publishedAt: "2026-02-31T00:00:00Z", resources: [], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", publishedAt: "2026-02-01T12:00:60Z", resources: [], metadata: {} },
    // 서명 정보는 없거나 객체다 — null 을 «서명 없음»으로 읽지 않는다.
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: null }], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", publishedAt: "2026-02-01T25:99:99+99:99", resources: [], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: "yes" }], metadata: {} }, null, "text",
    // 빈 서명 객체를 «서명됨»으로 읽지 않는다.
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: {} }], metadata: {} },
    // 형식이 다르거나 base64 가 아닌 서명도 마찬가지다.
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: { signatureBase64Encoded: "AAAA", signatureFormat: "unknown" } }], metadata: {} },
    { id: "mona.LinkedList", version: "1.1.0", resources: [{ name: "source-archive", type: "application/zip", checksum: "a".repeat(64), signing: { signatureBase64Encoded: "not-base64", signatureFormat: "cms-1.0.0" } }], metadata: {} },
    // 켈빈 기호(U+212A)는 소문자로 접으면 k 가 된다 — 다른 식별자다.
    { id: "\u212A.LinkedList", version: "1.1.0", resources: [], metadata: {} }]) {
    assert.equal((await call({ "package-info": packageInfo(respond(200, body), environment) }, "package-info", input)).failed, true, JSON.stringify(body));
  }
});

test("package-info 는 토큰·주소가 없거나 거절되면 무엇을 고칠지 알리고 토큰을 드러내지 않는다", async () => {
  const input = { scope: "mona", name: "LinkedList" };
  const ok = respond(200, { releases: {} });
  const missingToken = await call({ "package-info": packageInfo(ok, { REGISTRY_BASE_URL: environment.REGISTRY_BASE_URL }) }, "package-info", input);
  assert.match(missingToken.text, /SWIFTREGISTRY_TOKEN is not set/);
  assert.match((await call({ "package-info": packageInfo(ok, { SWIFTREGISTRY_TOKEN: "t" }) }, "package-info", input)).text, /REGISTRY_BASE_URL is not set/);
  assert.equal((await call({ "package-info": packageInfo(ok, { ...environment, REGISTRY_BASE_URL: "http://registry.example.com" }) }, "package-info", input)).failed, true);
  for (const [status, pattern] of [[400, /rejected the request as invalid/], [401, /rejected the token/], [403, /not allowed to read/], [404, /not found/], [500, /status 500/]] as const) {
    const result = await call({ "package-info": packageInfo(respond(status, {}), environment) }, "package-info", input);
    assert.equal(result.failed, true);
    assert.match(result.text, pattern);
    assert.ok(!result.text.includes("s3cret-token"));
  }
  // 읽지 않는 본문(오류 응답)은 닫는다.
  let cancelled = false;
  const open: Fetcher = async () => new Response(new ReadableStream<Uint8Array>({ cancel: () => void (cancelled = true) }), { status: 404 });
  assert.match((await call({ "package-info": packageInfo(open, environment) }, "package-info", input)).text, /not found/);
  assert.equal(cancelled, true);
  const unreachable: Fetcher = async () => {
    throw new Error("connect ECONNREFUSED with Authorization: Bearer s3cret-token");
  };
  const down = await call({ "package-info": packageInfo(unreachable, environment) }, "package-info", input);
  assert.match(down.text, /could not be reached/);
  assert.ok(!down.text.includes("s3cret-token"));
  // 경로를 바꿀 수 있는 값은 요청을 보내기 전에 거부한다.
  let requested = false;
  const spy: Fetcher = async () => ((requested = true), new Response("{}"));
  for (const bad of [{ scope: "..", name: "x" }, { scope: "mona", name: "a/b" }, { scope: "mona", name: "x", version: "1.0.0/../../admin" },
    // SemVer 가 아닌 버전은 레지스트리가 400 으로 거절한다 — 토큰을 실어 보내기 전에 거른다.
    { scope: "mona", name: "x", version: "latest" }, { scope: "mona", name: "x", version: "1.0" }, { scope: "mona", name: "x", version: "1..0" }, { scope: "mona", name: "x", version: "01.0.0" },
    // 서버가 Int 로 읽지 못하는 크기.
    { scope: "mona", name: "x", version: "9223372036854775808.0.0" }, { scope: "mona", name: "x", version: "1.0.99999999999999999999" }]) {
    assert.equal((await call({ "package-info": packageInfo(spy, environment) }, "package-info", bad)).failed, true);
  }
  assert.equal(requested, false);
});

test("package-info 는 응답을 끌기만 하는 레지스트리를 기한으로 끊는다", async () => {
  const input = { scope: "mona", name: "LinkedList" };
  // 헤더를 주지 않는 경우와, 헤더는 주고 본문을 주지 않는 경우.
  const aborted = (signal: AbortSignal) => new Promise<never>((_, reject) => signal.addEventListener("abort", () => reject(signal.reason)));
  const never = (signal: AbortSignal) => new ReadableStream<Uint8Array>({ start: (controller) => signal.addEventListener("abort", () => controller.error(signal.reason)) });
  const stalls: Fetcher[] = [(_, init) => aborted(init.signal), async (_, init) => new Response(never(init.signal))];
  for (const stall of stalls) {
    const result = await call({ "package-info": packageInfo(stall, environment, 20) }, "package-info", input);
    assert.equal(result.failed, true);
    assert.match(result.text, /did not answer in time/);
  }
});

test("package-info 는 상한을 넘는 응답을 다 읽지 않고 끊는다", async () => {
  const input = { scope: "mona", name: "LinkedList" };
  let pulled = 0;
  // 길이를 알리지 않고 끝없이 보내는 경우와, 길이를 크게 알리는 경우.
  const endless: Fetcher = async () => new Response(new ReadableStream<Uint8Array>({ pull: (controller) => (pulled += 1, controller.enqueue(new Uint8Array(1024 * 1024))) }));
  let cancelled = false;
  const declared: Fetcher = async () => new Response(new ReadableStream<Uint8Array>({ cancel: () => void (cancelled = true) }), { headers: { "content-length": String(1024 * 1024 * 1024) } });
  for (const huge of [endless, declared]) {
    const result = await call({ "package-info": packageInfo(huge, environment) }, "package-info", input);
    assert.equal(result.failed, true);
    assert.match(result.text, /too large/);
  }
  assert.ok(pulled < 16, `읽은 조각 ${pulled}`);
  // 길이만 보고 거절한 응답의 본문도 닫는다.
  assert.equal(cancelled, true);
});

test("import-request creates a mirror with an organization-scoped Bearer", async () => {
  const input = { organizationID: "11111111-1111-1111-1111-111111111111", name: "nio", kind: "git", upstreamURL: "https://github.com/apple/swift-nio" };
  const mirror = { ...input, id: "22222222-2222-2222-2222-222222222222" };
  let seen: Parameters<Fetcher> | undefined;
  const fetcher: Fetcher = async (...args) => { seen = args; return new Response(JSON.stringify(mirror), { status: 201 }); };
  const result = await call({ "import-request": importRequest(fetcher, environment) }, "import-request", input);
  assert.equal(result.failed, false);
  assert.deepEqual(result.output, mirror);
  assert.equal(seen?.[0], "https://registry.example.com/api/orgs/11111111-1111-1111-1111-111111111111/mirrors");
  assert.equal(seen?.[1].method, "POST");
  assert.equal(seen?.[1].redirect, "error");
  assert.equal(seen?.[1].headers.Authorization, "Bearer s3cret-token");
  assert.deepEqual(JSON.parse(seen?.[1].body ?? "{}"), { name: input.name, kind: input.kind, upstreamURL: input.upstreamURL });
  for (const status of [401, 403, 404, 409, 422, 500]) {
    const failure = await call({ "import-request": importRequest(respond(status, { secret: "provider-secret" }), environment) }, "import-request", input);
    assert.equal(failure.failed, true);
    assert.ok(!failure.text.includes("provider-secret") && !failure.text.includes(environment.SWIFTREGISTRY_TOKEN));
  }
  assert.equal((await call({ "import-request": importRequest(respond(201, { ...mirror, organizationID: "other" }), environment) }, "import-request", input)).failed, true);
});

test("import-request checks the upstream URL in the created mirror", async () => {
  const input = { organizationID: "11111111-1111-1111-1111-111111111111", name: "nio",
    kind: "git", upstreamURL: " https://source.example.invalid/team/nio " };
  const mirror = { ...input, id: "22222222-2222-2222-2222-222222222222", upstreamURL: input.upstreamURL.trim() };
  const accepted = await call({ "import-request": importRequest(respond(201, mirror), environment) }, "import-request", input);
  assert.equal(accepted.failed, false);
  assert.deepEqual(accepted.output, mirror);

  const other = { ...mirror, upstreamURL: "https://source.example.invalid/team/other" };
  const rejected = await call({ "import-request": importRequest(respond(201, other), environment) }, "import-request", input);
  assert.equal(rejected.failed, true);
  assert.equal(rejected.output, undefined);
});

test("analyze-graph 는 임시 프로젝트와 임시 HOME 에서 CLI 를 부르고 경로를 내보내지 않는다", async () => {
  const finding = { location: "SwiftPM", severity: "오류", package: "apple.swift-nio", summary: "양쪽으로 선언되었습니다.", recommendation: "하나로 통일하세요." };
  const seen: { args?: string[]; home?: string; registries?: string; empty?: boolean } = {};
  const respondCLI = (code: number, body: (directory: string) => unknown) => async (args: string[], home?: string): Promise<CLIResult> => {
    const directory = args[args.indexOf("--path") + 1]!;
    Object.assign(seen, { args, home, empty: home !== undefined && readdirSync(home).length === 0 });
    assert.ok(existsSync(join(directory, "Package.swift")) && existsSync(join(directory, "Package.resolved")));
    const registries = join(directory, ".swiftpm", "configuration", "registries.json");
    seen.registries = existsSync(registries) ? readFileSync(registries, "utf8") : undefined;
    return { code, stdout: JSON.stringify(body(directory)), stderr: "" };
  };
  const input = { packageResolved: '{"pins":[],"version":2}', registries: '{"registries":{},"version":1}' };
  const result = await call({ "analyze-graph": analyzeGraph(respondCLI(1, (directory) => ({ passed: false, pinCount: 2, findings: [finding], notices: [`[정보] registries.json이 없습니다(로컬 ${directory}/x)`] }))) },
    "analyze-graph", input);
  assert.deepEqual(result.output, { passed: false, pinCount: 2,
    findings: [{ severity: "오류", package: "apple.swift-nio", summary: finding.summary, recommendation: finding.recommendation }],
    notices: ["[정보] registries.json이 없습니다(로컬 <project>/x)"] });
  assert.deepEqual(seen.args?.slice(0, 3), ["analyze", "--json", "--path"]);
  // 사용자 수준 설정이 섞이지 않게 HOME 을 프로젝트와 다른 빈 디렉터리로 돌린다.
  assert.ok(seen.home !== undefined && seen.home !== seen.args?.[3] && seen.empty === true);
  assert.equal(seen.registries, input.registries);
  assert.equal(existsSync(seen.home!), false);
  // 문서의 passed 와 종료 코드가 어긋나면 통과로 내보내지 않는다.
  for (const [code, passed] of [[0, false], [1, true]] as const) {
    assert.equal((await call({ "analyze-graph": analyzeGraph(respondCLI(code, () => ({ passed, pinCount: 0, findings: [], notices: [] }))) }, "analyze-graph", input)).failed, true);
  }
  // 필드가 빠진 보고서를 «충돌 없음»으로 메우지 않는다.
  for (const report of [{ passed: true, pinCount: 0, notices: [] }, { passed: true, pinCount: 0, findings: [] }, { passed: true, findings: [], notices: [] }, { passed: true, pinCount: 0, findings: [{ severity: "오류" }], notices: [] }]) {
    assert.equal((await call({ "analyze-graph": analyzeGraph(respondCLI(0, () => report)) }, "analyze-graph", input)).failed, true, JSON.stringify(report));
  }
  // «통과»라면서 오류 등급 항목을 주거나, 실패라면서 오류 등급 항목이 없거나, 모르는 등급을 주면 실패로 돌려준다.
  const warning = { ...finding, severity: "경고" };
  for (const [code, report] of [[0, { passed: true, pinCount: 1, findings: [finding], notices: [] }], [1, { passed: false, pinCount: 1, findings: [warning], notices: [] }],
    [0, { passed: true, pinCount: 1, findings: [{ ...finding, severity: "error" }], notices: [] }]] as const) {
    assert.equal((await call({ "analyze-graph": analyzeGraph(respondCLI(code, () => report)) }, "analyze-graph", input)).failed, true, JSON.stringify(report));
  }
  // 경고만 있으면 통과다.
  assert.equal((await call({ "analyze-graph": analyzeGraph(respondCLI(0, () => ({ passed: true, pinCount: 1, findings: [warning], notices: [] }))) }, "analyze-graph", input)).output?.passed, true);
  const broken = async (args: string[]): Promise<CLIResult> => ({ code: 1, stdout: "", stderr: `Package.resolved를 파싱하지 못했습니다(${args[3]}/Package.resolved)\n` });
  const unreadable = await call({ "analyze-graph": analyzeGraph(broken) }, "analyze-graph", input);
  assert.equal(unreadable.failed, true);
  assert.ok(unreadable.text.includes("<project>/Package.resolved") && !unreadable.text.includes("swiftregistry-mcp-"));
});

test("signing-doctor 는 받은 PEM 과 신뢰 루트만으로 CLI 를 부른다", async () => {
  const seen: { args?: string[]; contents?: string[] } = {};
  const respondCLI = (code: number, count: number) => async (args: string[], home?: string): Promise<CLIResult> => {
    const files = args.filter((arg) => arg.endsWith(".pem"));
    Object.assign(seen, { args, contents: files.map((file) => readFileSync(file, "utf8")) });
    assert.ok(existsSync(args[args.indexOf("--trust-directory") + 1]!) && home !== undefined);
    const certificates = Array.from({ length: count }, (_, index) => ({ file: files[index], subject: "CN=Signer", decision: "untrustedRoot", diagnostic: { severity: "오류", title: "신뢰 루트로 이어지지 않습니다" } }));
    return { code, stdout: JSON.stringify({ certificates, notice: `폐기·차단 상태는 레지스트리에서만 확인할 수 있습니다. 신뢰 루트는 ${args[args.indexOf("--trust-directory") + 1]} 의 0개를 썼습니다.` }), stderr: "" };
  };
  const input = { certificates: ["LEAF"], intermediates: ["MID"], trustRoots: ["ROOT"] };
  const result = await call({ "signing-doctor": signingDoctor(respondCLI(1, 1)) }, "signing-doctor", input);
  assert.deepEqual(result.output?.certificates, [{ subject: "CN=Signer", decision: "untrustedRoot", diagnostic: { severity: "오류", title: "신뢰 루트로 이어지지 않습니다" } }]);
  assert.ok(!JSON.stringify(result.output).includes("swiftregistry-mcp-"));
  assert.deepEqual(seen.contents, ["LEAF", "MID", "ROOT"]);
  const args = seen.args!;
  assert.deepEqual(args.slice(0, 3), ["signing", "doctor", "--json"]);
  assert.ok(args[3]!.endsWith("certificate-0.pem") && args[args.indexOf("--intermediate") + 1]!.endsWith("intermediate-0.pem") && args[args.indexOf("--trust-root") + 1]!.endsWith("trust-root-0.pem"));
  // 이 컴퓨터에 설치된 신뢰 루트가 섞이지 않게 빈 신뢰 디렉터리를 지정한다.
  assert.ok(args.includes("--trust-directory"));
  // 인증서마다 결과가 하나씩 없으면 통과로 내보내지 않는다.
  assert.equal((await call({ "signing-doctor": signingDoctor(respondCLI(0, 0)) }, "signing-doctor", input)).failed, true);
  // 거절된 인증서가 있는데 종료 코드가 0 이거나, 모두 정상인데 0 이 아니면 내보내지 않는다.
  assert.equal((await call({ "signing-doctor": signingDoctor(respondCLI(0, 1)) }, "signing-doctor", input)).failed, true);
  const ok = (file: string | undefined) => ({ file, decision: "valid", diagnostic: { severity: "OK", title: "t" } });
  const healthy = (code: number) => async (args: string[]): Promise<CLIResult> => ({ code, stdout: JSON.stringify({ certificates: [ok(args[3])], notice: "n" }), stderr: "" });
  // 순서가 바뀌거나 같은 인증서의 결과가 두 번 오면, 진단이 다른 인증서의 것으로 읽히므로 내보내지 않는다.
  const two = { certificates: ["LEAF-A", "LEAF-B"], trustRoots: ["ROOT"] };
  const arranged = (pick: (args: string[]) => (string | undefined)[]) => async (args: string[]): Promise<CLIResult> => ({ code: 0, stdout: JSON.stringify({ certificates: pick(args).map(ok), notice: "n" }), stderr: "" });
  assert.equal((await call({ "signing-doctor": signingDoctor(arranged((args) => [args[3], args[4]])) }, "signing-doctor", two)).failed, false);
  assert.equal((await call({ "signing-doctor": signingDoctor(arranged((args) => [args[4], args[3]])) }, "signing-doctor", two)).failed, true);
  assert.equal((await call({ "signing-doctor": signingDoctor(arranged((args) => [args[3], args[3]])) }, "signing-doctor", two)).failed, true);
  assert.equal((await call({ "signing-doctor": signingDoctor(healthy(1)) }, "signing-doctor", input)).failed, true);
  assert.equal((await call({ "signing-doctor": signingDoctor(healthy(0)) }, "signing-doctor", input)).failed, false);
  // 판정이나 안내가 빠진 보고서는 실패로 돌려준다.
  for (const stdout of [(file: string) => ({ certificates: [{ file, subject: "CN=Signer" }], notice: "n" }), (file: string) => ({ certificates: [ok(file)] })]) {
    const partial = async (args: string[]): Promise<CLIResult> => ({ code: 0, stdout: JSON.stringify(stdout(args[3]!)), stderr: "" });
    assert.equal((await call({ "signing-doctor": signingDoctor(partial) }, "signing-doctor", input)).failed, true);
  }
});
