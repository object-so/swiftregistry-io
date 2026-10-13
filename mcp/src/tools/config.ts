import type { ToolHandler } from "../server.js";

/** SE-0292 의 스코프: ASCII 영숫자로 시작, 하이픈은 처음·끝·연속 불가, 1~39자(Core 의 `Scope` 와 같은 규칙). */
const SCOPE = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$/;

/**
 * 레지스트리 URL 을 검증한다. Core 의 규칙(절대 https, 호스트 있음, 자격 증명·query·fragment 없음)과 같고,
 * 공백·제어 문자가 든 값은 여기서 먼저 거부한다. 값은 고치지 않고 그대로 쓴다(Core 도 trim 만 한다).
 */
export function registryURL(raw: string): URL {
  const trimmed = raw.trim();
  // eslint 없이도 읽히게: 공백·제어 문자·역슬래시는 URL 파서가 조용히 고치므로 미리 막는다.
  if (trimmed === "" || /[\s\u0000-\u001f\u007f\\]/.test(trimmed)) throw new Error("The registry URL is not valid.");
  let url: URL;
  try {
    url = new URL(trimmed);
  } catch {
    throw new Error("The registry URL is not valid.");
  }
  if (url.protocol !== "https:" || url.hostname === "" || url.username !== "" || url.password !== "" || url.search !== "" || url.hash !== "" || trimmed.includes("?") || trimmed.includes("#")) {
    throw new Error("The registry URL must be an absolute https URL without credentials, a query or a fragment.");
  }
  // 호스트는 **두 파서가 똑같이 읽는 형태**만 받는다. JavaScript 의 `URL` 은 `127.1` 을 `127.0.0.1` 로, 국제화 이름을
  // punycode 로 고쳐 읽지만 Core(Foundation)와 SwiftPM 은 적힌 그대로 본다 — 어긋나면 인증 키가 맞지 않는다.
  // 그래서 영숫자·점·하이픈으로 적힌 이름이고 고쳐 읽은 결과가 원문과 같을 때만 받는다(IPv6 리터럴은 CLI 를 쓴다).
  const host = writtenHost(trimmed);
  if (host === undefined || url.hostname.toLowerCase() !== host.toLowerCase()) {
    throw new Error("The registry host must be written as a plain host name (letters, digits, dots and hyphens).");
  }
  return url;
}

/** URL 에 적힌 호스트와 포트(원문 그대로). 영숫자·점·하이픈으로 된 호스트가 아니면 undefined. */
const AUTHORITY = /^https:\/\/([A-Za-z0-9.-]+)(?::(\d+))?(?:\/|$)/i;
const writtenHost = (raw: string) => AUTHORITY.exec(raw)?.[1];

/**
 * SwiftPM 이 `authentication` 을 찾는 키: 소문자 호스트 + **URL 에 적힌** 포트(Core 의 `authKey` 와 같다).
 * 포트는 원문에서 읽는다 — `URL` 은 `:443` 처럼 기본 포트를 적은 것을 지워 버리는데, SwiftPM 은 적힌 포트를 키에 넣는다.
 */
function authenticationKey(raw: string): string {
  const [, host, port] = AUTHORITY.exec(raw)!;
  return port === undefined ? host!.toLowerCase() : `${host!.toLowerCase()}:${Number(port)}`;
}

/** 키를 정렬해 2칸 들여쓰기로 직렬화한다 — CLI 가 쓰는 파일과 같은 모양(끝에 개행 없음). */
function serialize(value: unknown): string {
  const sorted = (input: unknown): unknown =>
    Array.isArray(input)
      ? input.map(sorted)
      : input !== null && typeof input === "object"
        ? Object.fromEntries(Object.entries(input).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)).map(([key, item]) => [key, sorted(item)]))
        : input;
  return JSON.stringify(sorted(value), null, 2);
}

const generated = (fileName: string, content: string) => ({ fileName, path: `.swiftpm/configuration/${fileName}`, content });

/** `registries.json`. 토큰은 받지도 쓰지도 않는다 — 인증 방식의 선언(`type: token`)만 적는다. */
export const generateRegistries: ToolHandler = async (input) => {
  const raw = (input.registryURL as string).trim();
  registryURL(raw);
  const scopes = (input.scopes as string[] | undefined) ?? [];
  for (const scope of scopes) if (!SCOPE.test(scope)) throw new Error("A scope is not valid (SE-0292: 1-39 ASCII letters, digits and single hyphens, not at either end).");
  const keys = scopes.length === 0 ? ["[default]"] : scopes;
  // 대소문자만 다른 스코프는 SwiftPM 에서 같은 스코프다 — 키가 둘 생기지 않게 거부한다.
  if (new Set(keys.map((key) => key.toLowerCase())).size !== keys.length) throw new Error("The scopes contain a duplicate.");
  return generated(
    "registries.json",
    serialize({
      authentication: input.declareTokenAuthentication === false ? {} : { [authenticationKey(raw)]: { type: "token" } },
      registries: Object.fromEntries(keys.map((key) => [key, { url: raw }])),
      version: 1,
    }),
  );
};

/** 레지스트리 식별자(`scope.name`). 이름은 영숫자로 시작하고 `-`·`_` 를 쓸 수 있다(1~100자). */
const IDENTIFIER = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\.[A-Za-z0-9](?:[A-Za-z0-9]|[-_](?=[A-Za-z0-9])){0,99}$/;

/**
 * mirrors.json 의 한쪽 끝. CLI(`mirror add`)는 로컬 경로·ssh 같은 형태도 받지만, 여기서는 **자격 증명이 낄 수 없는
 * 두 형태**만 받는다: 자격 증명·query·fragment 없는 https URL, 그리고 레지스트리 식별자. 그 밖의 형태는 CLI 를 쓴다.
 */
function endpoint(raw: string): string {
  const trimmed = raw.trim();
  if (IDENTIFIER.test(trimmed)) return trimmed;
  if (/^https:\/\//i.test(trimmed) && !/[\s\u0000-\u001f\u007f\\?#]/.test(trimmed)) {
    try {
      const url = new URL(trimmed);
      if (url.hostname !== "" && url.username === "" && url.password === "") return trimmed;
    } catch {
      // 아래에서 거부한다.
    }
  }
  throw new Error("A mirror endpoint must be an https URL without credentials, a query or a fragment, or a registry identifier (scope.name). Use the swiftregistry CLI for other forms.");
}

/** `mirrors.json`. 같은 `original` 은 한 번만 쓸 수 있다(뒤의 것이 앞의 것을 조용히 덮지 않게 거부한다). */
export const generateMirrors: ToolHandler = async (input) => {
  const mappings = (input.mappings as { original: string; mirror: string }[]).map((mapping) => ({
    mirror: endpoint(mapping.mirror),
    original: endpoint(mapping.original),
  }));
  if (new Set(mappings.map((mapping) => mapping.original)).size !== mappings.length) throw new Error("The mappings contain the same original twice.");
  return generated("mirrors.json", serialize({ object: mappings, version: 1 }));
};

/**
 * 프로젝트 종류별 연결 절차. 명령만 안내하고 아무 파일도 건드리지 않는다. 토큰 값은 절차에 넣지 않는다.
 *
 * 🔴 URL 과 스코프는 **셸 명령 문자열에 그대로 들어간다** — 받은 사람이나 에이전트가 그 줄을 셸에서 실행한다.
 * `;`·`|`·`$`·백틱·따옴표 같은 문자는 URL 로는 유효해도 명령을 바꾸므로, 거부 목록이 아니라 허용 목록으로 좁힌다
 * 대괄호도 뺀다 — 셸은 따옴표 없는 `[ab]` 를 경로 이름으로 펼친다(Core 는 값을 따옴표 안에 넣으므로 대괄호를 받지만,
 * 여기서는 명령 줄에 따옴표 없이 놓인다).
 */
const SHELL_SAFE_URL = /^[A-Za-z0-9:/._-]+$/;

export const setupInstructions: ToolHandler = async (input) => {
  const raw = (input.registryURL as string).trim();
  registryURL(raw);
  if (!SHELL_SAFE_URL.test(raw)) throw new Error("The registry URL contains characters that are not allowed in a command line.");
  const scope = input.scope as string | undefined;
  if (scope !== undefined && !SCOPE.test(scope)) throw new Error("The scope is not valid.");
  const xcode = input.projectKind !== "swiftPackage";
  const scopeFlag = scope === undefined ? "" : ` --scope ${scope}`;
  return {
    steps: [
      {
        title: "Configure the registry",
        detail: xcode
          ? "Writes registries.json into the Xcode project's shared SwiftPM configuration (xcshareddata/swiftpm/configuration). Run it in the directory that contains the project or workspace. If that directory holds more than one workspace or project, the command configures only the first one it finds: add --path <the .xcworkspace or .xcodeproj> and run it once for each one you use. Add --dry-run to preview the change."
          : "Writes .swiftpm/configuration/registries.json next to Package.swift. Run it in the package directory. Add --dry-run to preview the change.",
        commands: [`swiftregistry setup ${xcode ? "xcode" : "package"} --url ${raw}${scopeFlag}`],
      },
      {
        title: "Authenticate",
        // `--token-stdin` 을 붙이지 않는다: 붙이면 EOF 까지 읽느라 멈춘 것처럼 보이고 입력한 토큰이 화면에 남는다.
        detail:
          "Prompts for the token without echoing it, stores it in ~/.netrc (mode 0600) and declares token authentication for the registry host in the user-level registries.json. In CI or scripts, pipe the token from your secret store and add --token-stdin instead (or set SWIFTREGISTRY_TOKEN). Never put the token on the command line.",
        commands: [`swiftregistry login --registry ${raw}`],
      },
      {
        title: "Verify",
        // 해석은 CLI 에 맡긴다: `resolve-test` 가 프로젝트 종류를 탐지해 SwiftPM 이면 `swift package resolve` 를,
        // Xcode 면 그 워크스페이스·프로젝트를 지정해 `xcodebuild` 를 부른다(대상을 고르지 않은 `xcodebuild` 는 다른
        // 프로젝트를 해석하거나 실패할 수 있다).
        detail: "Diagnoses the configuration, then actually resolves dependencies through the registry. resolve-test detects the package, workspace or project in the current directory and resolves that one.",
        commands: ["swiftregistry doctor", "swiftregistry resolve-test"],
      },
    ],
  };
};
