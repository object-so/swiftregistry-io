import type { ToolHandler } from "../server.js";
import { registryURL } from "./config.js";
import { pick, releaseList, releaseMetadata, SEMVER } from "./upstream.js";

const UNEXPECTED = "The registry returned an unexpected response.";

/** 레지스트리에 보내는 요청 하나. 테스트는 가짜를 넣는다. */
export type Fetcher = (url: string, init: { headers: Record<string, string>; redirect: "error"; signal: AbortSignal; method?: string; body?: string }) => Promise<Pick<Response, "status" | "headers" | "body">>;

const SCOPE = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$/;
const NAME = /^[A-Za-z0-9](?:[A-Za-z0-9]|[-_](?=[A-Za-z0-9])){0,99}$/;
// 서버는 major·minor·patch 를 Swift 의 Int 로 읽는다 — 그 범위를 넘는 버전은 서버가 400 으로 거절하므로 보내지 않는다.
// 이 검사는 뻔히 틀린 값을 토큰을 싣기 전에 거르는 용도다. 무엇이 유효한 버전인지는 레지스트리가 정하며(400 처리 참고),
// 두 파서를 완전히 같게 만들려는 것이 아니다.
const INT_MAX = 9223372036854775807n;
const requestable = (version: string) => {
  const core = SEMVER.exec(version);
  return core !== null && core.slice(1, 4).every((part) => BigInt(part!) <= INT_MAX);
};
const SUPPLY_CHAIN_NOTICE = "Signatures check integrity and signer identity. Malware checks are separate, and signing keys and CI permissions need protection. Scanner outages and outdated data can miss recent vulnerabilities. The policy decision reflects evidence at publication.";
const TIMEOUT_MS = 30_000;
// 응답 본문의 상한. 버전이 수천 개인 패키지의 목록도 이보다 훨씬 작다.
const MAX_BODY_BYTES = 4 * 1024 * 1024;
const TOO_LARGE = "The registry response is too large.";

/** 본문을 상한까지만 읽어 JSON 으로 푼다 — 끝없이 큰 응답이 이 프로세스의 메모리를 다 쓰지 못한다. JSON 이 아니면 undefined. */
async function readJSON(response: Pick<Response, "headers" | "body">): Promise<unknown> {
  if (Number(response.headers.get("content-length")) > MAX_BODY_BYTES) throw new Error(TOO_LARGE);
  const reader = response.body?.getReader();
  const chunks: Uint8Array[] = [];
  for (let size = 0; reader !== undefined; ) {
    const { done, value } = await reader.read();
    if (done) break;
    if ((size += value.byteLength) > MAX_BODY_BYTES) {
      await reader.cancel().catch(() => undefined);
      throw new Error(TOO_LARGE);
    }
    chunks.push(value);
  }
  try {
    return JSON.parse(Buffer.concat(chunks).toString("utf8"));
  } catch {
    return undefined;
  }
}
// ASCII 글자만 접는다. `toLowerCase()` 는 켈빈 기호(U+212A) 같은 글자를 `k` 로 접어, 다른 식별자를 같다고 보게 된다.
const fold = (value: string) => value.replace(/[A-Z]/g, (letter) => letter.toLowerCase());
const same = (a: string, b: string) => fold(a) === fold(b);
// 레지스트리는 빌드 메타데이터(`+…`)로 릴리스를 구분하지 않는다 — `1.0.0+ios` 를 물으면 `1.0.0` 이 온다.
const withoutBuild = (version: string) => version.split("+")[0];

/**
 * 레지스트리의 읽기 API 로 패키지를 조회한다. 주소는 `REGISTRY_BASE_URL`, 토큰은 `SWIFTREGISTRY_TOKEN` 에서 읽는다.
 * 토큰은 Authorization 헤더로만 보내고 결과·오류 문구에 넣지 않는다. 리다이렉트는 따라가지 않는다(토큰이 다른
 * 호스트로 가지 않게).
 */
export const packageInfo =
  (fetcher: Fetcher = fetch as unknown as Fetcher, environment: Record<string, string | undefined> = process.env, timeoutMs = TIMEOUT_MS): ToolHandler =>
  async (input) => {
    const scope = input.scope as string;
    const name = input.name as string;
    const version = input.version as string | undefined;
    const includeSupplyChain = input.includeSupplyChain === true;
    if (includeSupplyChain && version === undefined) throw new Error("Supply chain evidence requires a release version.");
    if (!SCOPE.test(scope) || !NAME.test(name) || (version !== undefined && !requestable(version))) {
      throw new Error("The package scope, name or version is not valid.");
    }
    const base = environment.REGISTRY_BASE_URL?.trim();
    if (!base) throw new Error("REGISTRY_BASE_URL is not set. Set it to the registry URL (https).");
    registryURL(base);
    const token = environment.SWIFTREGISTRY_TOKEN?.trim();
    if (!token) throw new Error("SWIFTREGISTRY_TOKEN is not set. Create a read token in the dashboard and provide it through the environment.");

    const path = [scope, name, ...(version === undefined ? [] : [version])].map(encodeURIComponent).join("/");
    const query = includeSupplyChain ? "?include=supply-chain" : "";
    // 헤더를 기다리는 동안과 본문을 읽는 동안을 한 기한으로 묶는다 — 응답을 끌기만 하는 레지스트리가 호출을 붙잡아 두지 못한다.
    const signal = AbortSignal.timeout(timeoutMs);
    let response;
    let body: unknown;
    try {
      response = await fetcher(`${base.replace(/\/+$/, "")}/${path}${query}`, {
        headers: { Accept: "application/vnd.swift.registry.v1+json", Authorization: `Bearer ${token}` },
        redirect: "error",
        signal,
      });
      // 본문은 성공일 때만 읽는다. JSON 이 아니면 아래에서 «예상과 다른 응답»이 된다.
      body = response.status === 200 ? await readJSON(response) : undefined;
    } catch (error) {
      if (signal.aborted) throw new Error("The registry did not answer in time.");
      if (error instanceof Error && error.message === TOO_LARGE) throw error;
      // 원인(주소·네트워크)의 세부는 넣지 않는다 — 오류 객체에 요청 헤더가 딸려 올 수 있다.
      throw new Error("The registry could not be reached.");
    } finally {
      // 어떤 경로로 끝나든 본문을 닫는다(오류 응답, 길이 초과, 읽다 만 경우) — 그대로 두면 연결이 기한까지 붙잡혀 있다.
      // 다 읽은 본문에는 아무 일도 하지 않는다.
      await response?.body?.cancel().catch(() => undefined);
    }
    if (response.status === 400) throw new Error("The registry rejected the request as invalid (400). Check the scope, name and version.");
    if (response.status === 401) throw new Error("The registry rejected the token (401). Check that SWIFTREGISTRY_TOKEN is valid and not expired or revoked.");
    if (response.status === 403) throw new Error("The token is not allowed to read this package (403). Use a token of the organization that owns it.");
    if (response.status === 404) throw new Error("The package or release was not found (404).");
    if (response.status !== 200) throw new Error(`The registry answered with status ${response.status}.`);

    // 응답은 쓰기 전에 통째로 검증한다(upstream.ts) — 모양이 다른 응답에서 버전이나 자원을 지어내지 않는다.
    if (version === undefined) {
      const { releases, metadata } = releaseList(body, UNEXPECTED);
      if (metadata?.id !== undefined && !same(metadata.id, `${scope}.${name}`)) {
        throw new Error("The registry returned a different package than the one requested.");
      }
      // 회수된(yanked) 릴리스는 목록에 남되 `problem` 을 단다 — 받을 수 있는 버전만 돌려준다.
      return { scope, name, versions: Object.keys(releases).filter((key) => releases[key]!.problem === undefined) };
    }
    const release = releaseMetadata(body, UNEXPECTED);
    // 물은 패키지·버전의 응답인지 확인한다 — 경로 처리나 캐시의 실수로 다른 것이 오면 성공으로 내보내지 않는다.
    if (!same(release.id, `${scope}.${name}`) || withoutBuild(release.version) !== withoutBuild(version)) {
      throw new Error("The registry returned a different package or release than the one requested.");
    }
    const evidence = release.supplyChain;
    const supplyChain = evidence ? {
      ...pick(evidence, ["publishAuthorization", "provenanceVerified", "sbomLinked"]),
      ...(evidence.policyEvaluation ? { policyEvaluation: pick(evidence.policyEvaluation, ["decision", "evaluatedAt", "osvCoverage"]) } : {}),
    } : null;
    return {
      scope,
      name,
      release: {
        ...(includeSupplyChain ? { supplyChain, supplyChainNotice: SUPPLY_CHAIN_NOTICE } : {}),
        ...pick(release, ["version", "publishedAt"]),
        resources: release.resources.map((resource) => ({
          ...pick(resource, ["name", "type", "checksum"]),
          signed: resource.signing !== undefined,
        })),
      },
    };
  };

/** Creates an organization mirror profile; never follows redirects with credentials. */
export const importRequest =
  (fetcher: Fetcher = fetch as unknown as Fetcher, environment: Record<string, string | undefined> = process.env, timeoutMs = TIMEOUT_MS): ToolHandler =>
  async (input) => {
    const { organizationID, name, kind, upstreamURL } = input;
    if (typeof organizationID !== "string" || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(organizationID) ||
        typeof name !== "string" || !name.trim() || name.length > 200 || /[\x00-\x1f\x7f]/.test(name) ||
        (kind !== "git" && kind !== "registry") || typeof upstreamURL !== "string") throw new Error("Invalid mirror request.");
    let upstream: URL;
    try { upstream = new URL(upstreamURL); } catch { throw new Error("Invalid upstream URL."); }
    if (!["https:", "http:", "ssh:"].includes(upstream.protocol) || upstream.username || upstream.password || upstream.search || upstream.hash) throw new Error("Invalid upstream URL.");
    const base = environment.APP_BASE_URL?.trim() || environment.REGISTRY_BASE_URL?.trim();
    if (!base) throw new Error("APP_BASE_URL or REGISTRY_BASE_URL is not set.");
    registryURL(base);
    const token = environment.SWIFTREGISTRY_TOKEN?.trim();
    if (!token) throw new Error("SWIFTREGISTRY_TOKEN is not set. Provide an organization mirror:admin token.");
    const signal = AbortSignal.timeout(timeoutMs);
    let response;
    let body: unknown;
    try {
      response = await fetcher(`${base.replace(/\/+$/, "")}/api/orgs/${encodeURIComponent(organizationID)}/mirrors`, {
        method: "POST", headers: { Accept: "application/json", "Content-Type": "application/json", Authorization: `Bearer ${token}` },
        redirect: "error", signal, body: JSON.stringify({ name, kind, upstreamURL }),
      });
      body = response.status === 201 ? await readJSON(response) : undefined;
    } catch (error) {
      if (signal.aborted) throw new Error("The registry did not answer in time.");
      if (error instanceof Error && error.message === TOO_LARGE) throw error;
      throw new Error("The registry could not be reached.");
    } finally { await response?.body?.cancel().catch(() => undefined); }
    if (response.status === 401) throw new Error("The registry rejected the token (401).");
    if (response.status === 403) throw new Error("A mirror:admin token for this organization is required (403).");
    if (response.status !== 201) throw new Error(`The registry answered with status ${response.status}.`);
    if (!body || typeof body !== "object" || Array.isArray(body)) throw new Error(UNEXPECTED);
    const result = body as Record<string, unknown>;
    if (typeof result.id !== "string" || !/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(result.id) ||
        typeof result.organizationID !== "string" || !same(result.organizationID, organizationID) || result.name !== name || result.kind !== kind ||
        result.upstreamURL !== upstreamURL.trim()) throw new Error(UNEXPECTED);
    // Do not echo arbitrary response keys (including credentials or provider errors).
    return pick(result, ["id", "organizationID", "name", "kind", "upstreamURL"]);
  };
