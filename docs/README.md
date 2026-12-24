# docs — 제품 · 개발 문서

Swift Registry의 개발·운영 문서를 모아 둔 곳입니다. 이 페이지는 색인입니다.

규칙의 정본은 [`AGENTS.md`](../AGENTS.md)이고, 기여 요약은 [`CONTRIBUTING.md`](../CONTRIBUTING.md), 보안 신고는
[`SECURITY.md`](../SECURITY.md), 변경 이력은 [`CHANGELOG.md`](../CHANGELOG.md)에 있습니다. 작업 추적은
[로드맵 #1](https://github.com/object-so/swiftregistry-io/issues/1)에서 합니다. 공개 사이트의 `/docs` 페이지는
`web/`에서 따로 관리합니다.

## 운영

| 문서 | 내용 |
|---|---|
| [운영 런북](operations/runbook.md) | 온프레미스 운영 |
| [배포와 유지보수 계획](operations/maintenance.md) | 주기별 점검, 릴리스 순서, 장애 대응, 기한이 있는 항목 |
| [배포 티어 계약](operations/pipeline-tiers.md) | 검증 단계, 배포 시점과 절차 |
| [백업과 복구](operations/backup.md) | 백업 대상, 감시, 시크릿 |
| [재해 복구](operations/disaster-recovery.md) | 복구 절차의 정본 |
| [아티팩트 GC](operations/artifact-gc.md) | GC 운영 전제와 종료 불명 복구 |
| [MinIO 이미지 게시](operations/minio-image.md) | 이미지 게시와 pull 인증 |
| [서명 CA](operations/signing-ca.md) | 레지스트리 서명 CA 운영 |
| [웹 런타임 패키지 범위](operations/web-runtime-package-scope.md) | 웹 런타임 패키지 |
| [Helm 테스트 이미지 빌드 검증](operations/helm-image-proof.md) | Helm 검증용 이미지 |
| [Growth 전환·복귀](operations/growth-cutover.md) | Growth 구성 전환 런북 |
| [토스 자동결제 연동 준비안](operations/tosspayments-onboarding.md) | 결제 연동 준비 |
| [취약점·런타임 검증](vulnerability-scanning.md) | 취약점 검사 |

## 사용과 개발

- [로컬 publish/resolve 왕복](QUICKSTART-local.md)
- [CI·통합 가이드](ci-integration.md)
- [아웃바운드 프록시](outbound-network.md)
- [보안 검증 체크리스트](security-checklist.md)
- [감사 이벤트 매핑](audit-coverage.md)
- [테스트 기기 가이드](testing-devices.md)
- [재해 복구 안내](disaster-recovery.md): 정본은 위의 `operations/disaster-recovery.md`
- [Enterprise ID·감사 연동 계획 초안](enterprise-identity-plan.md)

웹:
[문서 검증 계약](web-documentation-validation.md) ·
[디자인 기반](web-design-foundation.md) ·
[드롭다운](web-custom-select.md) ·
[문구와 메타데이터](web-copy-seo.md) ·
[콘솔 정렬](web-console-alignment.md) ·
[공개·인증 화면 정렬](web-public-auth-alignment.md)

## 설계 계약과 조사 기록

| 디렉터리 | 내용 |
|---|---|
| [`adr/`](adr/) | 의사결정 기록 |
| [`p2-host-org/`](p2-host-org/) | 호스트 분리, 조직·Team·패키지 권한. 시작점: [호스트 계약](p2-host-org/host-contract.md), [권한 계약](p2-host-org/team-rbac-contract.md), [조합표](p2-host-org/host-auth-org-role-matrix.md) |
| [`p3-auth/`](p3-auth/) | 운영자 인증·인가·콘솔, 계정 연결, 소셜 로그인. 시작점: [영향표와 재인가·되돌림 기준](p3-auth/impact-and-rollback.md) |
| [`p4-validation/`](p4-validation/) | 발행 정책, 규격 원장, 검증 근거. 시작점: [수용 원장](p4-validation/acceptance-ledger.md) |

## 작업 기록

현재 작업 순서는 [s18 계획](s18-closeout/plan.md)입니다([`AGENTS.md` 2절](../AGENTS.md#2-작업-선택과-보존)).

아래는 지난 작업의 기록입니다. `AGENTS.md`가 직접 인용하는 문서(r1 명세, r4·r5 원장)를 빼고는 현재 절차의 근거로 쓰지 않습니다.

- `r1`~`r7`: [r1](r1-develop-workflow/) · [r2](r2-release-and-runner/) · [r3](r3-gc-and-security/) · [r4](r4-web/) ·
  [r5](r5-enterprise/) · [r6](r6-billing/) · [r7](r7-reconciliation/)
- `s0`~`s8`: [s0](s0-signup-lockdown/) · [s1](s1-design-parity/) · [s2](s2-mail/) · [s3](s3-legal/) · [s4](s4-billing/) ·
  [s5](s5-dashboard/) · [s6](s6-sso/) · [s7](s7-enterprise/) · [s8](s8-reconciliation/)
- `s10`~`s17`: [s10](s10-design-closeout/) · [s11](s11-legal-values/) · [s12](s12-billing-renewal/) ·
  [s13](s13-billing-history/) · [s14](s14-reconciliation/) · [s15](s15-release-catchup/) ·
  [s16](s16-registry-complete/) · [s17](s17-closeout/)

## 작성 스타일

- 산문은 **한국어**(합니다체)로 작성합니다.
- 코드·식별자·명령어·파일 경로·URL·라벨·Conventional Commit 키워드는 영문 원형을 유지합니다.
- 이해를 돕는 곳에는 **Mermaid** 코드블록을 사용합니다.
- 과장·이모지 없이 사실 위주로 씁니다. 결정과 블로커는 관련 GitHub Issue에 기록합니다.
