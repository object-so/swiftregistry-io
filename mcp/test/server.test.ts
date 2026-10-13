import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { InMemoryTransport } from "@modelcontextprotocol/sdk/inMemory.js";
import { Ajv2020 } from "ajv/dist/2020.js";
import { loadContracts, TOOL_NAMES, type ToolName } from "../src/contracts.js";
import { createServer, type ToolHandler } from "../src/server.js";

async function connect(handlers: Partial<Record<ToolName, ToolHandler>> = {}) {
  const [clientSide, serverSide] = InMemoryTransport.createLinkedPair();
  await createServer(handlers).connect(serverSide);
  const client = new Client({ name: "test", version: "0" });
  await client.connect(clientSide);
  return client;
}

test("계약 9종이 이름·모드·토큰 필요 여부를 적고 스키마가 컴파일된다", () => {
  const contracts = loadContracts();
  assert.deepEqual(contracts.map((contract) => contract.name), [...TOOL_NAMES]);
  const ajv = new Ajv2020({ strict: true, validateFormats: false });
  for (const contract of contracts) {
    assert.ok(contract.mode === "offline" || contract.mode === "online", contract.name);
    assert.equal(typeof contract.requiresToken, "boolean", contract.name);
    // 토큰이 필요한 도구는 온라인 도구뿐이다.
    if (contract.requiresToken) assert.equal(contract.mode, "online", contract.name);
    ajv.compile(contract.inputSchema);
    ajv.compile(contract.outputSchema);
  }
  assert.deepEqual(
    contracts.filter((contract) => contract.mode === "online").map((contract) => contract.name),
    ["package-info", "import-request"],
  );
});

test("서버가 도구 9종을 계약대로 나열한다", async () => {
  const client = await connect();
  const { tools } = await client.listTools();
  assert.deepEqual(tools.map((tool) => tool.name), [...TOOL_NAMES]);
  const info = tools.find((tool) => tool.name === "package-info");
  assert.deepEqual(info?._meta, { "swiftregistry/mode": "online", "swiftregistry/requiresToken": true });
  assert.ok(tools.every((tool) => tool.inputSchema.type === "object" && tool.outputSchema?.type === "object"));
});

test("입력은 계약으로 검증하고, 구현이 없으면 그렇게 알린다", async () => {
  const client = await connect();
  const invalid = await client.callTool({ name: "generate-mirrors", arguments: { mappings: [] } });
  assert.equal(invalid.isError, true);
  assert.match(JSON.stringify(invalid.content), /Invalid input/);
  const unknownField = await client.callTool({ name: "generate-mirrors", arguments: { mappings: [{ original: "a", mirror: "b" }], token: "x" } });
  assert.equal(unknownField.isError, true);
  const stub = await client.callTool({ name: "generate-mirrors", arguments: { mappings: [{ original: "a", mirror: "b" }] } });
  assert.equal(stub.isError, true);
  assert.match(JSON.stringify(stub.content), /not implemented yet/);
  const unknown = await client.callTool({ name: "nope", arguments: {} });
  assert.equal(unknown.isError, true);
});

test("package-info 의 출력은 목록과 릴리스 가운데 정확히 하나다", async () => {
  const base = { scope: "acme", name: "kit" };
  const release = { version: "1.0.0", resources: [] };
  const violates = async (output: Record<string, unknown>) => {
    const client = await connect({ "package-info": async () => output });
    return (await client.callTool({ name: "package-info", arguments: base })).isError === true;
  };
  assert.equal(await violates({ ...base, versions: ["1.0.0"] }), false);
  assert.equal(await violates({ ...base, release }), false);
  assert.equal(await violates(base), true);
  assert.equal(await violates({ ...base, versions: [], release }), true);
});

test("계약 파일이 도구 목록과 다르면 읽지 않는다", () => {
  const directory = mkdtempSync(join(tmpdir(), "contracts-"));
  for (const contract of loadContracts()) writeFileSync(join(directory, `${contract.name}.json`), JSON.stringify(contract));
  assert.equal(loadContracts(directory).length, TOOL_NAMES.length);
  writeFileSync(join(directory, "new-tool.json"), "{}");
  assert.throws(() => loadContracts(directory), /도구 목록과 다르다/);
});

test("도구가 던진 오류는 도구 오류로 돌려준다", async () => {
  const client = await connect({
    "generate-mirrors": async () => {
      throw new Error("registry unreachable");
    },
  });
  const result = await client.callTool({ name: "generate-mirrors", arguments: { mappings: [{ original: "a", mirror: "b" }] } });
  assert.equal(result.isError, true);
  assert.match(JSON.stringify(result.content), /generate-mirrors failed: registry unreachable/);
});

test("출력도 계약으로 검증한다", async () => {
  const good = { fileName: "mirrors.json", path: ".swiftpm/configuration/mirrors.json", content: "{}" };
  const client = await connect({ "generate-mirrors": async () => good });
  const result = await client.callTool({ name: "generate-mirrors", arguments: { mappings: [{ original: "a", mirror: "b" }] } });
  assert.deepEqual(result.structuredContent, good);
  const broken = await connect({ "generate-mirrors": async () => ({ fileName: "mirrors.json" }) });
  const violation = await broken.callTool({ name: "generate-mirrors", arguments: { mappings: [{ original: "a", mirror: "b" }] } });
  assert.equal(violation.isError, true);
  assert.match(JSON.stringify(violation.content), /violates its contract/);
});
