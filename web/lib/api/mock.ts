import type { components } from "./management";

// ⚠️ 모킹 경계 — 서버 API 미구현 구간을 위한 임시 데이터다. 대시보드(#69)에서 실제 클라이언트
// (createManagementClient/unwrap)로 교체한다. 타입은 OpenAPI 생성 스키마에 고정되어 계약과 함께 변한다.

type Me = components["schemas"]["Me"];
type Org = components["schemas"]["Org"];
type TokenMetadata = components["schemas"]["TokenMetadata"];

export const mockMe: Me = {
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

export const mockOrgs: Org[] = [
  {
    id: "00000000-0000-0000-0000-0000000000a1",
    name: "Acme",
    slug: "acme",
    role: "owner",
    claimedScope: "acme",
    createdAt: "2026-06-01T00:00:00Z",
  },
];

export const mockTokens: TokenMetadata[] = [
  {
    id: "00000000-0000-0000-0000-0000000000b1",
    name: "ci-publish",
    scopes: ["package:publish", "org:read"],
    lastUsedAt: "2026-06-28T09:00:00Z",
    revoked: false,
    createdAt: "2026-06-20T00:00:00Z",
  },
];

/// 임시 메트릭 — status/대시보드 카드용. label은 UI 라벨이므로 key로 두고 페이지에서 로케일 번역한다
/// (t.dash.metrics[key]). 실제 API 스키마가 생기면 교체.
export type MetricKey = "uptime90" | "downloads30" | "publishes30";

export interface MockMetric {
  key: MetricKey;
  value: string;
  delta?: { value: string; direction: "up" | "down" | "flat" };
}

export const mockMetrics: MockMetric[] = [
  { key: "uptime90", value: "99.98%" },
  { key: "downloads30", value: "1.2M", delta: { value: "+8.4%", direction: "up" } },
  { key: "publishes30", value: "318", delta: { value: "+12", direction: "up" } },
];

// ─────────────────────────────────────────────────────────────────────────────
// 카탈로그·status 모킹 (#68). registry-read(SE-0292)는 목록/검색·status API가 없으므로
// 이 표면들은 모킹 어댑터로 제공한다. 실제 카탈로그 API가 생기면 lib/api/client.ts로 교체한다.
//
// ⚠️ 이 mock은 registry-read 응답의 drop-in이 아니라 **UI 표시용 view 모델**이다. 실연동 시:
//   - 버전 목록: registry-read `/{scope}/{name}`(ReleaseList) = { [version]: {url, problem?} } 맵을 배열로 변환.
//   - 발행일(publishedAt): ReleaseList엔 없고 per-version `/{scope}/{name}/{version}`(ReleaseMetadata)에서 가져와야 함.
// ─────────────────────────────────────────────────────────────────────────────

export interface MockRelease {
  version: string;
  /** UI 표시용 — 실연동 시 per-version ReleaseMetadata에서 채운다(ReleaseList엔 없음). */
  publishedAt: string;
}

export interface MockPackage {
  scope: string;
  name: string;
  summary: string;
  latestVersion: string;
  downloads30d: number;
  /** 공개 표면(카탈로그·상세)은 public만 노출한다 — private는 존재/이름조차 누출하면 안 된다(#68 Codex). */
  visibility: "public" | "private";
  releases: MockRelease[];
}

export const mockPackages: MockPackage[] = [
  {
    scope: "mona",
    name: "LinkedList",
    summary: "이중 연결 리스트 자료구조 — SE-0292 예제 패키지.",
    latestVersion: "1.2.0",
    downloads30d: 48210,
    visibility: "public",
    releases: [
      { version: "1.2.0", publishedAt: "2026-06-20T00:00:00Z" },
      { version: "1.1.0", publishedAt: "2026-05-02T00:00:00Z" },
      { version: "1.0.0", publishedAt: "2026-03-11T00:00:00Z" },
    ],
  },
  {
    scope: "acme",
    name: "NetworkKit",
    summary: "async/await 기반 경량 HTTP 클라이언트.",
    latestVersion: "0.9.3",
    downloads30d: 15630,
    visibility: "public",
    releases: [
      { version: "0.9.3", publishedAt: "2026-06-25T00:00:00Z" },
      { version: "0.9.2", publishedAt: "2026-06-01T00:00:00Z" },
    ],
  },
  {
    scope: "acme",
    name: "DesignTokens",
    summary: "사내 디자인 토큰을 Swift 타입으로 노출하는 비공개 패키지.",
    latestVersion: "3.4.1",
    downloads30d: 2870,
    visibility: "private",
    releases: [{ version: "3.4.1", publishedAt: "2026-06-28T00:00:00Z" }],
  },
  {
    scope: "swiftlang",
    name: "Collections",
    summary: "고성능 컬렉션 자료구조 모음.",
    latestVersion: "1.1.4",
    downloads30d: 302140,
    visibility: "public",
    releases: [
      { version: "1.1.4", publishedAt: "2026-06-18T00:00:00Z" },
      { version: "1.1.3", publishedAt: "2026-04-22T00:00:00Z" },
    ],
  },
];

/// 공개 카탈로그·검색용 — public 패키지만. private는 인증된 대시보드(#69)에서만 노출한다.
export const publicPackages: MockPackage[] = mockPackages.filter(
  (p) => p.visibility === "public",
);

/// 패키지 조회. `includePrivate=false`(기본)면 public만 — 공개 상세 페이지가 private를 404로 처리해
/// 존재/이름을 누출하지 않게 한다.
export function findMockPackage(
  scope: string,
  name: string,
  includePrivate = false,
): MockPackage | undefined {
  return mockPackages.find(
    (p) =>
      (includePrivate || p.visibility === "public") &&
      p.scope.toLowerCase() === scope.toLowerCase() &&
      p.name.toLowerCase() === name.toLowerCase(),
  );
}

export type StatusLevel = "operational" | "degraded" | "down";

/// 자체 인프라 구성요소 — 이름은 UI 라벨이므로 로케일별로 번역한다(페이지에서 t.status.componentNames[key]).
export type ComponentKey = "registryApi" | "downloads" | "publish" | "web";

export interface MockComponent {
  key: ComponentKey;
  status: StatusLevel;
}

export interface MockStatus {
  overall: StatusLevel;
  uptime90d: string;
  /** 90일 일별 상태(오래된→최신). status 바 렌더용. */
  history: StatusLevel[];
  components: MockComponent[];
}

// 90일 히스토리 — 대부분 정상, 몇 개 degraded/down(스크린샷 톤 재현). 결정적(랜덤 미사용).
const HISTORY_90D: StatusLevel[] = Array.from({ length: 90 }, (_, i) => {
  if (i === 27) return "down";
  if (i === 61 || i === 62) return "degraded";
  return "operational";
});

export const mockStatus: MockStatus = {
  overall: "operational",
  uptime90d: "99.98%",
  history: HISTORY_90D,
  components: [
    { key: "registryApi", status: "operational" },
    { key: "downloads", status: "operational" },
    { key: "publish", status: "operational" },
    { key: "web", status: "operational" },
  ],
};

type Mirror = components["schemas"]["Mirror"];
type MirrorReport = components["schemas"]["MirrorReport"];

// ⚠️ 모킹 — 미러 프로필(엔드포인트) 목록. 실제 연동은 #222. `name`은 프로필 라벨(예: "company-ios"),
// `upstreamURL`은 미러 엔드포인트, `kind`는 git/registry 프로필을 구분한다(저장소별 매핑 아님 — 아래 별도).
export const mockMirrors: Mirror[] = [
  {
    id: "00000000-0000-0000-0000-0000000000b1",
    organizationID: "00000000-0000-0000-0000-0000000000a1",
    name: "company-ios",
    kind: "git",
    upstreamURL: "https://git.company.internal",
  },
  {
    id: "00000000-0000-0000-0000-0000000000b2",
    organizationID: "00000000-0000-0000-0000-0000000000a1",
    name: "internal-registry",
    kind: "registry",
    upstreamURL: "https://registry.company.internal",
  },
];

// ⚠️ 모킹 — 저장소별 원본→미러 매핑(mirrors.json 내용). OpenAPI Mirror 타입엔 없는 별도 개념이라
// 로컬 타입으로 둔다. 실제 연동은 #222.
export interface MirrorMapping {
  original: string;
  mirror: string;
}

export const mockMirrorMappings: MirrorMapping[] = [
  // SwiftPM 미러는 original URL을 정확한 스펠링으로 매칭한다(.git 유무 구분) — 프로젝트가
  // 어느 형태로 선언했든 치환되도록 canonical·.git 두 형태를 모두 등록한다.
  { original: "https://github.com/apple/swift-log", mirror: "https://git.company.internal/mirrors/apple/swift-log.git" },
  { original: "https://github.com/apple/swift-log.git", mirror: "https://git.company.internal/mirrors/apple/swift-log.git" },
  { original: "https://github.com/apple/swift-collections", mirror: "https://git.company.internal/mirrors/apple/swift-collections.git" },
  { original: "https://github.com/apple/swift-collections.git", mirror: "https://git.company.internal/mirrors/apple/swift-collections.git" },
  { original: "https://github.com/vapor/vapor", mirror: "https://git.company.internal/mirrors/vapor/vapor.git" },
  { original: "https://github.com/vapor/vapor.git", mirror: "https://git.company.internal/mirrors/vapor/vapor.git" },
];

// ⚠️ 모킹 — no-github-required 진단 리포트. CLI `swiftregistry mirror check`와 동일 계약(#72/#77):
// status는 #72 DependencyMirrorStatus, pass는 위반 0 **및** 무효 URL 0일 때만 참(보수적).
// registry_miss만 위반으로 계수하며(공개 호스트 + 미러 매핑 없음), 위반 1건 + 무효 URL 1건으로 FAIL 경로를 재현한다.
export const mockMirrorReport: MirrorReport = {
  dependencies: [
    {
      repositoryURL: "https://github.com/apple/swift-log",
      status: "resolved",
      resolvedScope: "apple",
      resolvedName: "swift-log",
    },
    {
      repositoryURL: "https://github.com/apple/swift-collections",
      status: "resolved",
      resolvedScope: "apple",
      resolvedName: "swift-collections",
    },
    {
      repositoryURL: "https://git.company.internal/tools/design-system",
      status: "not_public",
    },
    {
      repositoryURL: "https://github.com/pointfreeco/swift-composable-architecture",
      status: "registry_miss",
    },
  ],
  violationCount: 1,
  pass: false,
  invalidURLs: ["htps://packages.example/legacy-tool.git"],
};
