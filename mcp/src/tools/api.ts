import type { ToolHandler } from "../server.js";
import { registryURL } from "./config.js";

/** 레지스트리에 보내는 요청 하나. 테스트는 가짜를 넣는다. */
export type Fetcher = (url: string, init: { headers: Record<string, string>; redirect: "error" }) => Promise<{ status: number; json(): Promise<unknown> }>;

const SCOPE = /^[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}$/;
const NAME = /^[A-Za-z0-9](?:[A-Za-z0-9]|[-_](?=[A-Za-z0-9])){0,99}$/;
// SemVer 2.0.0(semver.org 의 정규식). 레지스트리도 버전을 SemVer 로 파싱하고 아니면 400 을 준다 — 보내기 전에 거른다.
const VERSION =
  /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?(?:\+([0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$/;
const same = (a: string, b: string) => a.toLowerCase() === b.toLowerCase();
// 레지스트리는 빌드 메타데이터(`+…`)로 릴리스를 구분하지 않는다 — `1.0.0+ios` 를 물으면 `1.0.0` 이 온다.
const withoutBuild = (version: string) => version.split("+")[0];

/**
 * 레지스트리의 읽기 API 로 패키지를 조회한다. 주소는 `REGISTRY_BASE_URL`, 토큰은 `SWIFTREGISTRY_TOKEN` 에서 읽는다.
 * 토큰은 Authorization 헤더로만 보내고 결과·오류 문구에 넣지 않는다. 리다이렉트는 따라가지 않는다(토큰이 다른
 * 호스트로 가지 않게).
 */
export const packageInfo =
  (fetcher: Fetcher = fetch as unknown as Fetcher, environment: Record<string, string | undefined> = process.env): ToolHandler =>
  async (input) => {
    const scope = input.scope as string;
    const name = input.name as string;
    const version = input.version as string | undefined;
    if (!SCOPE.test(scope) || !NAME.test(name) || (version !== undefined && (version.length > 256 || !VERSION.test(version)))) {
      throw new Error("The package scope, name or version is not valid.");
    }
    const base = environment.REGISTRY_BASE_URL?.trim();
    if (!base) throw new Error("REGISTRY_BASE_URL is not set. Set it to the registry URL (https).");
    registryURL(base);
    const token = environment.SWIFTREGISTRY_TOKEN?.trim();
    if (!token) throw new Error("SWIFTREGISTRY_TOKEN is not set. Create a read token in the dashboard and provide it through the environment.");

    const path = [scope, name, ...(version === undefined ? [] : [version])].map(encodeURIComponent).join("/");
    let response;
    try {
      response = await fetcher(`${base.replace(/\/+$/, "")}/${path}`, {
        headers: { Accept: "application/vnd.swift.registry.v1+json", Authorization: `Bearer ${token}` },
        redirect: "error",
      });
    } catch {
      // 원인(주소·네트워크)의 세부는 넣지 않는다 — 오류 객체에 요청 헤더가 딸려 올 수 있다.
      throw new Error("The registry could not be reached.");
    }
    if (response.status === 401) throw new Error("The registry rejected the token (401). Check that SWIFTREGISTRY_TOKEN is valid and not expired or revoked.");
    if (response.status === 403) throw new Error("The token is not allowed to read this package (403). Use a token of the organization that owns it.");
    if (response.status === 404) throw new Error("The package or release was not found (404).");
    if (response.status !== 200) throw new Error(`The registry answered with status ${response.status}.`);

    const body = (await response.json()) as Record<string, any>;
    if (version === undefined) {
      const releases = body.releases;
      // 버전을 키로 하는 객체여야 한다. 배열도 `object` 라서 따로 거르고(아니면 `"0"` 이 버전으로 나간다), 키가 버전이
      // 아니면 지어낸 버전을 돌려주게 되므로 실패로 돌려준다.
      if (releases === null || typeof releases !== "object" || Array.isArray(releases) || !Object.keys(releases).every((key) => VERSION.test(key))) {
        throw new Error("The registry returned an unexpected response.");
      }
      // 회수된(yanked) 릴리스는 목록에 남되 `problem` 을 단다 — 받을 수 있는 버전만 돌려준다.
      return { scope, name, versions: Object.keys(releases).filter((key) => releases[key]?.problem === undefined) };
    }
    // 물은 패키지·버전의 응답인지 확인한다 — 경로 처리나 캐시의 실수로 다른 것이 오면 성공으로 내보내지 않는다.
    if (typeof body.id !== "string" || !same(body.id, `${scope}.${name}`) || typeof body.version !== "string" || withoutBuild(body.version) !== withoutBuild(version)) {
      throw new Error("The registry returned a different package or release than the one requested.");
    }
    // 자원 목록이 없거나 모양이 다르면 «자원이 없는 릴리스»로 꾸미지 않고 실패로 돌려준다.
    const resources: Record<string, any>[] | undefined = Array.isArray(body.resources) ? body.resources : undefined;
    if (!resources?.every((resource) => typeof resource?.name === "string" && typeof resource.type === "string" && typeof resource.checksum === "string")) {
      throw new Error("The registry returned an unexpected response.");
    }
    return {
      scope,
      name,
      release: {
        version: body.version,
        ...(typeof body.publishedAt === "string" ? { publishedAt: body.publishedAt } : {}),
        resources: resources.map((resource) => ({
          name: resource.name as string,
          type: resource.type as string,
          checksum: resource.checksum as string,
          signed: resource.signing !== undefined && resource.signing !== null,
        })),
      },
    };
  };

/** 미러 요청은 아직 지원하지 않는다 — 관리 API 가 세션 인증뿐이다(#392). 무엇을 하면 되는지 알려 준다. */
export const importRequest: ToolHandler = async () => {
  throw new Error("import-request is not supported yet: the management API accepts dashboard sessions only. Request the mirror in the dashboard (Mirrors) as an organization owner.");
};
