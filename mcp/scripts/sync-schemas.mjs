// contracts/mcp(정본)의 도구 계약을 mcp/schemas(런타임 참조)로 복사한다. 정본이 없으면(패키지만 떼어 낸 경우)
// 이미 있는 사본을 그대로 쓴다. `--check` 는 복사하지 않고 두 곳이 같은지만 본다.
import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = join(here, "..", "..", "contracts", "mcp");
const target = join(here, "..", "schemas");
const list = (dir) => readdirSync(dir).filter((name) => name.endsWith(".json")).sort();

if (!existsSync(source)) {
  console.error("contracts/mcp 가 없어 mcp/schemas 의 사본을 그대로 쓴다.");
} else if (process.argv.includes("--check")) {
  const same =
    existsSync(target) &&
    JSON.stringify(list(source)) === JSON.stringify(list(target)) &&
    list(source).every((name) => readFileSync(join(source, name), "utf8") === readFileSync(join(target, name), "utf8"));
  if (!same) {
    console.error("mcp/schemas 가 contracts/mcp 와 다르다. `pnpm sync-schemas` 를 실행해 커밋할 것.");
    process.exit(1);
  }
} else {
  mkdirSync(target, { recursive: true });
  for (const name of list(target)) rmSync(join(target, name));
  for (const name of list(source)) cpSync(join(source, name), join(target, name));
}
