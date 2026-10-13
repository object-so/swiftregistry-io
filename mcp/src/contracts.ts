import { readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

/** 도구 9종의 이름. `contracts/mcp` 의 파일 이름과 같다. */
export const TOOL_NAMES = [
  "setup-instructions",
  "generate-registries",
  "generate-mirrors",
  "analyze-graph",
  "no-github-check",
  "signing-doctor",
  "ci-snippet",
  "package-info",
  "import-request",
] as const;

export type ToolName = (typeof TOOL_NAMES)[number];
type JSONSchema = Record<string, unknown>;

/** 도구 하나의 계약. 정본은 `contracts/mcp/<name>.json` 이고 런타임은 `mcp/schemas` 의 사본을 읽는다. */
export interface ToolContract {
  name: ToolName;
  title: string;
  description: string;
  /** offline: 네트워크와 토큰 없이 동작한다. online: 레지스트리 API 를 부른다. */
  mode: "offline" | "online";
  requiresToken: boolean;
  inputSchema: JSONSchema;
  outputSchema: JSONSchema;
}

// 컴파일된 파일은 dist/src 에 놓인다 — 스키마는 패키지 루트의 schemas/ 에 있다.
const schemaDirectory = join(dirname(fileURLToPath(import.meta.url)), "..", "..", "schemas");

export function loadContracts(directory: string = schemaDirectory): ToolContract[] {
  // 계약 파일과 도구 목록은 정확히 같아야 한다 — 파일만 더하고 목록을 잊으면 그 도구가 조용히 빠진다.
  const files = readdirSync(directory).filter((file) => file.endsWith(".json")).sort();
  const expected = TOOL_NAMES.map((name) => `${name}.json`).sort();
  if (JSON.stringify(files) !== JSON.stringify(expected)) {
    throw new Error(`계약 파일이 도구 목록과 다르다: ${files.join(", ")}`);
  }
  return TOOL_NAMES.map((name) => {
    const contract = JSON.parse(readFileSync(join(directory, `${name}.json`), "utf8")) as ToolContract;
    if (contract.name !== name) throw new Error(`계약의 이름이 파일 이름과 다르다: ${name}`);
    return contract;
  });
}
