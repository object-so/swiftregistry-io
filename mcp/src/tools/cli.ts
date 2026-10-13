import { execFile } from "node:child_process";
import { mkdtemp, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { ToolHandler } from "../server.js";

/** CLI 를 한 번 부른 결과. 종료 코드가 0 이 아니어도 표준 출력을 함께 돌려준다(검사 명령은 위반이 있으면 1 로 끝난다). */
export interface CLIResult {
  code: number;
  stdout: string;
  stderr: string;
}
export type CLIRunner = (args: string[]) => Promise<CLIResult>;

/**
 * 설치된 `swiftregistry` CLI 를 부른다. 로직이 크고 보안에 민감한 도구는 다시 구현하지 않고 CLI 의 결과를 그대로 쓴다 —
 * 그래야 CLI·서버와 항상 같은 답을 낸다. 실행 파일은 `SWIFTREGISTRY_CLI`(없으면 PATH 의 `swiftregistry`)이고,
 * 셸을 거치지 않으며 인자는 배열로만 넘긴다.
 */
export const runCLI: CLIRunner = (args) =>
  new Promise((resolve, reject) => {
    const binary = process.env.SWIFTREGISTRY_CLI || "swiftregistry";
    execFile(binary, args, { maxBuffer: 16 * 1024 * 1024, timeout: 60_000 }, (error, stdout, stderr) => {
      if (error && (error as NodeJS.ErrnoException).code === "ENOENT") {
        reject(new Error("The swiftregistry CLI was not found. Install it and put it on PATH, or set SWIFTREGISTRY_CLI to its path. This tool runs the CLI so that its result matches the CLI and the server."));
      } else if (error && typeof error.code !== "number") {
        reject(new Error("The swiftregistry CLI could not be run."));
      } else {
        resolve({ code: typeof error?.code === "number" ? error.code : 0, stdout, stderr });
      }
    });
  });

/** CLI 가 표준 오류에 낸 설명의 마지막 줄(사람이 읽는 실패 사유). CLI 는 입력 값을 되비추지 않는다. */
const reason = (result: CLIResult) => result.stderr.trim().split("\n").pop() || "The swiftregistry CLI failed.";

function parse(result: CLIResult): Record<string, unknown> {
  try {
    return JSON.parse(result.stdout) as Record<string, unknown>;
  } catch {
    throw new Error(reason(result));
  }
}

const AUTH = { registryToken: "token", netrcData: "netrc" } as const;

/** `swiftregistry ci generate --json`. 출력은 CLI 의 것을 그대로 돌려준다. */
export const ciSnippet =
  (run: CLIRunner = runCLI): ToolHandler =>
  async (input) => {
    const signing = (input.signing ?? {}) as { certificatePath?: string; keyPath?: string; verificationEnabled?: boolean };
    const option = (flag: string, value: unknown) => (typeof value === "string" ? [flag, value] : []);
    const result = await run([
      "ci", "generate", "--json",
      "--platform", input.platform as string,
      "--auth", AUTH[input.authMode as keyof typeof AUTH],
      "--registry-url", input.registryURL as string,
      ...option("--scope", input.scope),
      ...option("--tenant", input.tenant),
      ...option("--package-path", input.packagePath),
      ...option("--xcode-project-path", input.xcodeProjectPath),
      ...option("--signing-certificate", signing.certificatePath),
      ...option("--signing-key", signing.keyPath),
      ...(signing.verificationEnabled ? ["--verify-signatures"] : []),
    ]);
    if (result.code !== 0) throw new Error(reason(result));
    return parse(result);
  };

/**
 * `swiftregistry mirror check --json`. CLI 는 프로젝트 디렉터리를 읽으므로, 받은 `Package.resolved` 를 임시 디렉터리의
 * 빈 패키지 옆에 두고 검사한 뒤 지운다. 위반이 있으면 CLI 는 1 로 끝나지만 보고서는 표준 출력에 있다.
 */
export const noGithubCheck =
  (run: CLIRunner = runCLI): ToolHandler =>
  async (input) => {
    const directory = await mkdtemp(join(tmpdir(), "swiftregistry-mcp-"));
    try {
      await writeFile(join(directory, "Package.swift"), '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "check")\n');
      await writeFile(join(directory, "Package.resolved"), input.packageResolved as string);
      const args = ["mirror", "check", "--json", "--path", directory];
      if (input.policy === "failOnRegistryMiss") {
        args.push("--fail-on-registry-miss");
        if (typeof input.mirrorMap === "string") {
          await writeFile(join(directory, "mirror-map.json"), input.mirrorMap);
          args.push("--mirror-map", join(directory, "mirror-map.json"));
        }
      } else {
        args.push("--deny-public-host");
      }
      const result = await run(args);
      let report: { passed?: unknown; violationCount?: unknown; items?: Record<string, unknown>[] };
      try {
        report = parse(result);
      } catch (error) {
        // CLI 의 사유에는 임시 프로젝트의 경로가 들어 있다 — 호출한 쪽에는 의미가 없으므로 지운다.
        const real = await realpath(directory).catch(() => directory);
        throw new Error((error as Error).message.split(real).join("<project>").split(directory).join("<project>"));
      }
      // `location` 은 CLI 가 읽은 임시 프로젝트의 이름표라 의미가 없다 — 뺀다.
      const items = (report.items ?? []).map(({ location: _location, ...item }) => item);
      const violations = items.filter((item) => item.isViolation === true).length;
      // 보고서가 스스로 어긋나면(위반이 있는데 통과, 수가 다름, 종료 코드와 다름) 통과로 내보내지 않는다.
      if (report.violationCount !== violations || report.passed !== (violations === 0) || (result.code === 0) !== (violations === 0)) {
        throw new Error("The swiftregistry CLI returned an inconsistent report.");
      }
      return { passed: violations === 0, violationCount: violations, items };
    } finally {
      await rm(directory, { recursive: true, force: true });
    }
  };
