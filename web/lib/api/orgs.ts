import { cache } from "react";
import { authenticatedGet } from "@/lib/auth/session";
import type { components } from "./management";

export type OrgMembership = components["schemas"]["OrgMembership"];
export type OrgPackage = components["schemas"]["OrgPackage"];

/// 대시보드 "내 조직" 목록 — 서버 컴포넌트 전용(#222). `dashboard/layout.tsx`의 인증 가드를 통과한
/// 뒤에만 호출되므로 세션은 항상 존재한다고 가정하되, 방어적으로 미인증이면 빈 배열을 반환한다
/// (레이아웃이 이미 리다이렉트를 처리했으므로 페이지가 이 경우까지 갈 일은 없다).
export const getMyOrgs = cache(async (): Promise<OrgMembership[]> => {
  const response = await authenticatedGet("/api/orgs");
  if (!response || response.status === 401) return [];
  if (!response.ok) {
    throw new Error(`조직 목록 조회 실패(GET /api/orgs → ${response.status})`);
  }
  return (await response.json()) as OrgMembership[];
});

/// 주어진 조직들이 소유한 scope에 속한 패키지 전체(비공개 포함) — 조직별 `GET …/packages`를 병렬
/// 호출해 합친다. 대시보드가 보여줄 조직 수는 소규모라 N+1이 문제되지 않는다.
///
/// getMyOrgs()와 동일하게 401(세션 없음/만료)만 "표시할 게 없음"으로 흡수하고, 그 외 non-2xx는
/// throw한다 — 5xx를 조용히 빈 배열로 뭉치면 "패키지가 실데이터로 연동됐다"는 배너 문구 아래서
/// 백엔드 장애가 정상적인 빈 상태처럼 보인다(#222 Codex 지적).
export async function getPackagesForOrgs(orgs: OrgMembership[]): Promise<OrgPackage[]> {
  const lists = await Promise.all(
    orgs.map(async (org): Promise<OrgPackage[]> => {
      const response = await authenticatedGet(`/api/orgs/${org.id}/packages`);
      if (!response || response.status === 401) return [];
      if (!response.ok) {
        throw new Error(`조직 패키지 조회 실패(GET /api/orgs/${org.id}/packages → ${response.status})`);
      }
      return (await response.json()) as OrgPackage[];
    }),
  );
  return lists.flat();
}
