import { execFile } from "node:child_process";
import { mkdir, mkdtemp, realpath, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { ToolHandler } from "../server.js";
import { analyzeReport, certificateFields, ERROR, pick, signingReport } from "./upstream.js";

const INCONSISTENT = "The swiftregistry CLI returned an inconsistent report.";

/** CLI 를 한 번 부른 결과. 종료 코드가 0 이 아니어도 표준 출력을 함께 돌려준다(검사 명령은 위반이 있으면 1 로 끝난다). */
export interface CLIResult {
  code: number;
  stdout: string;
  stderr: string;
}
/** `home` 을 주면 CLI 의 HOME 을 그 디렉터리로 바꾼다 — 사용자 수준 설정(~/.swiftpm)이 결과에 섞이지 않게 한다. */
export type CLIRunner = (args: string[], home?: string) => Promise<CLIResult>;

/**
 * 설치된 `swiftregistry` CLI 를 부른다. 로직이 크고 보안에 민감한 도구는 다시 구현하지 않고 CLI 의 결과를 그대로 쓴다 —
 * 그래야 CLI·서버와 항상 같은 답을 낸다. 실행 파일은 `SWIFTREGISTRY_CLI`(없으면 PATH 의 `swiftregistry`)이고,
 * 셸을 거치지 않으며 인자는 배열로만 넘긴다.
 */
export const runCLI: CLIRunner = (args, home) =>
  new Promise((resolve, reject) => {
    const binary = process.env.SWIFTREGISTRY_CLI || "swiftregistry";
    // Offline commands do not need the registry token or other credentials held by the MCP process.
    const env: NodeJS.ProcessEnv = {};
    for (const key of ["PATH", "HOME", "TMPDIR", "TMP", "TEMP", "LANG", "LC_ALL", "LC_CTYPE", "TZ", "SystemRoot"]) {
      if (process.env[key] !== undefined) env[key] = process.env[key];
    }
    if (home !== undefined) env.HOME = home;
    execFile(binary, args, { maxBuffer: 16 * 1024 * 1024, timeout: 60_000, env }, (error, stdout, stderr) => {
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

const PACKAGE_STUB = '// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "check")\n';

/**
 * 임시 디렉터리에 `project`(받은 내용을 두는 곳)와 `home`(CLI 의 HOME 으로 쓰는 빈 디렉터리)을 만들어 일하고, 끝나면 지운다.
 * 둘을 따로 두는 이유: HOME 이 프로젝트와 같으면 CLI 가 프로젝트의 설정을 사용자 수준 설정으로 한 번 더 읽는다.
 * 결과와 오류 문구에서는 그 경로를 `<project>`·`<home>` 으로 바꾼다(내부 경로를 내보내지 않는다).
 */
async function inTemporaryProject<T>(work: (project: string, home: string, scrub: (text: string) => string) => Promise<T>): Promise<T> {
  const base = await mkdtemp(join(tmpdir(), "swiftregistry-mcp-"));
  const real = await realpath(base).catch(() => base);
  const scrub = (text: string) =>
    [real, base].reduce((result, root) => result.split(join(root, "project")).join("<project>").split(join(root, "home")).join("<home>").split(root).join("<project>"), text);
  try {
    await mkdir(join(base, "project"));
    await mkdir(join(base, "home"));
    return await work(join(base, "project"), join(base, "home"), scrub);
  } catch (error) {
    throw new Error(scrub(error instanceof Error ? error.message : String(error)));
  } finally {
    await rm(base, { recursive: true, force: true });
  }
}

/**
 * `swiftregistry analyze --json`. 받은 `Package.resolved`(와 `registries.json`)를 임시 프로젝트에 두고 분석한다.
 * HOME 은 따로 만든 빈 디렉터리로 돌린다 — CLI 는 사용자 수준 registries.json 을 병합하는데, 도구의 답이 그것에 좌우되면 안 된다.
 */
export const analyzeGraph =
  (run: CLIRunner = runCLI): ToolHandler =>
  async (input) =>
    inTemporaryProject(async (directory, home, scrub) => {
      await writeFile(join(directory, "Package.swift"), PACKAGE_STUB);
      await writeFile(join(directory, "Package.resolved"), input.packageResolved as string);
      if (typeof input.registries === "string") {
        await mkdir(join(directory, ".swiftpm", "configuration"), { recursive: true });
        await writeFile(join(directory, ".swiftpm", "configuration", "registries.json"), input.registries);
      }
      const result = await run(["analyze", "--json", "--path", directory], home);
      const report = analyzeReport(parse(result), INCONSISTENT);
      // CLI 는 오류 등급 항목(충돌)이 있으면 `passed` 를 거짓으로 하고 0 이 아닌 코드로 끝난다. 셋이 서로 어긋나면
      // 통과로 내보내지 않는다.
      const conflict = report.findings.some((finding) => finding.severity === ERROR);
      if (report.passed !== (result.code === 0) || report.passed === conflict) throw new Error(INCONSISTENT);
      return {
        passed: report.passed,
        pinCount: report.pinCount,
        findings: report.findings.map((finding) => pick(finding, ["severity", "package", "summary", "recommendation"])),
        notices: report.notices.map(scrub),
      };
    });

/**
 * `swiftregistry signing doctor --json`. 받은 PEM 을 임시 파일로 두고 진단한다. 신뢰 루트는 **받은 것만** 쓴다 —
 * 빈 신뢰 디렉터리를 지정해, 이 컴퓨터에 설치된 신뢰 루트가 판정에 섞이지 않게 한다.
 */
export const signingDoctor =
  (run: CLIRunner = runCLI): ToolHandler =>
  async (input) =>
    inTemporaryProject(async (directory, home, scrub) => {
      const save = async (kind: string, values: unknown) =>
        Promise.all(
          ((values as string[] | undefined) ?? []).map(async (pem, index) => {
            const path = join(directory, `${kind}-${index}.pem`);
            await writeFile(path, pem);
            return path;
          }),
        );
      const certificates = await save("certificate", input.certificates);
      const intermediates = await save("intermediate", input.intermediates);
      const trustRoots = await save("trust-root", input.trustRoots);
      await mkdir(join(directory, "trust"));
      const result = await run(
        ["signing", "doctor", "--json", ...certificates, ...intermediates.flatMap((path) => ["--intermediate", path]),
          ...trustRoots.flatMap((path) => ["--trust-root", path]), "--trust-directory", join(directory, "trust")],
        home,
      );
      const report = signingReport(parse(result), INCONSISTENT);
      // `file` 은 임시 경로라 결과에 옮기지 않는다.
      // CLI 는 거절된 인증서(오류 등급)가 하나라도 있으면 0 이 아닌 코드로 끝난다 — 종료 코드와 어긋나면 내보내지 않는다.
      const rejected = report.certificates.some((certificate) => certificate.diagnostic.severity === ERROR);
      // 결과는 넘긴 인증서와 같은 순서로 하나씩 와야 한다(`file` 로 확인한다) — 아니면 진단이 다른 인증서의 것으로 읽힌다.
      const inOrder = report.certificates.length === certificates.length && report.certificates.every((certificate, index) => certificate.file === certificates[index]);
      if (!inOrder || rejected !== (result.code !== 0)) throw new Error(INCONSISTENT);
      return {
        certificates: report.certificates.map((certificate) => ({
          ...pick(certificate, certificateFields),
          diagnostic: pick(certificate.diagnostic, ["severity", "title", "detail"]),
        })),
        notice: scrub(report.notice),
      };
    });
