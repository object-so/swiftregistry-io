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
    name: "개발자",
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

/// 임시 메트릭 — status/대시보드 카드용. 실제 API 스키마가 생기면(#68/#69) 교체한다.
export interface MockMetric {
  label: string;
  value: string;
  delta?: { value: string; direction: "up" | "down" | "flat" };
  status?: "operational" | "degraded" | "down";
}

export const mockMetrics: MockMetric[] = [
  { label: "가동률 (90일)", value: "99.98%", status: "operational" },
  { label: "다운로드 (30일)", value: "1.2M", delta: { value: "+8.4%", direction: "up" } },
  { label: "퍼블리시 (30일)", value: "318", delta: { value: "+12", direction: "up" } },
];
