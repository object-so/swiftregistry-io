# infra — 인프라 (Terraform · Helm · 엔터프라이즈 설치)

Swift Registry의 배포·운영 인프라를 정의합니다. 3가지 배포 모델(Cloud, Enterprise Cloud, Enterprise Server)에 대응하는 Terraform 스택, Kubernetes용 Helm 차트, 고객 관리형 설치 자산을 담습니다.

## 현재 상태

이른 단계(early phased build, pre-1.0)이며 모든 하위 디렉터리는 아직 비어 있습니다.

- AWS 호스팅(Cloud)과 클라우드 인프라는 **Phase 13**에서 채워집니다(저비용 우선 MVP).
- 엔터프라이즈(Helm/Terraform 성장 단계, 전용 테넌트, 고객 관리형 설치)는 **Phase 15**에서 확장됩니다.

## 리전·비용 원칙

- 리전: **`ap-northeast-2`(서울)** 고정.
- **최저 비용 우선**: 초기 MVP는 RDS·EKS·NAT·ALB·WAF를 회피합니다. 대신 S3 + CloudFront + Route 53 + ACM, 단일 소형 EC2/Lightsail에 Docker Compose, S3 야간 PostgreSQL 백업으로 운영합니다.
- redirect와 canonical-host 처리는 CloudFront/Route 53 계층이 담당합니다(`swiftregistry.io` 정본, `.net`·`www`는 301-redirect; 두 호스팅 영역 모두 Route 53에 존재).

## 디렉터리 구조

```
infra/
  aws/terraform/
    cheap-seoul/        저비용 서울 MVP (S3+CloudFront+Route53+ACM, 단일 EC2/Lightsail, 야간 PG 백업) — Phase 13
    growth/             성장 단계 스택 (수요 증가 시 관리형 서비스로 단계적 확장)
    enterprise-cloud/   전용 테넌트·프라이빗 엔드포인트·SSO/SCIM·SLA용 스택
  helm/
    swift-registry/     Kubernetes 배포용 Helm 차트 (Enterprise Server/Cloud)
  enterprise/
    install/            고객 관리형 설치 (Docker Compose → Helm/Terraform)
    airgap/             에어갭(폐쇄망) 설치 자산
    backup-restore/     백업·복구 절차와 도구
```

## 배포 모델과의 매핑

| 배포 모델 | 주 사용 디렉터리 |
|---|---|
| Cloud (멀티테넌트 SaaS) | `aws/terraform/cheap-seoul` → 이후 `growth` |
| Enterprise Cloud (전용 테넌트) | `aws/terraform/enterprise-cloud` |
| Enterprise Server (고객 관리형, 에어갭) | `enterprise/install`, `enterprise/airgap`, `helm/swift-registry` |

## 개발/운영 메모

- Terraform/Helm 적용은 AWS CLI 프로필 또는 CI OIDC 자격증명을 사용합니다(`AWS_REGION=ap-northeast-2`, `AWS_PROFILE`). 시크릿은 배포 환경에서 주입하며 커밋하지 않습니다.
- 로컬 개발은 이 디렉터리의 클라우드 인프라가 아니라 루트 `make dev`(Docker Compose: PostgreSQL·Redis·MinIO·Mailpit)로 합니다.
- 프로덕션 백업(PostgreSQL 덤프와 아티팩트를 S3로)과 복구 실증은 `scripts/backup-prod.sh`·`scripts/restore-drill.sh`가 합니다. AWS 쪽 리소스는 `infra/aws/backup/template.yml`, 타이머 유닛은 `infra/systemd/`, 절차는 `docs/operations/backup.md`에 있습니다.
