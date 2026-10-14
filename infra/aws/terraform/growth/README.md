# Growth — 관리형 서비스로 확장하는 설계

이 디렉터리는 #126의 아키텍처 문서와 Terraform 스켈레톤입니다. **배포 가능한 스택이 아닙니다.**
`main.tf`는 일곱 서비스의 설계 목록만 표현합니다. AWS provider, resource, data source, module,
원격 backend가 없으며 AWS 자격 증명도 요구하지 않습니다. 출력은 실제 리소스 ID나 엔드포인트가 아닙니다.
리전은 `ap-northeast-2`로 제한합니다. 프로젝트의 기존 Swift·Node 의존성은 변경하지 않습니다.

## 출발점과 전환 조건

[`cheap-seoul`](../cheap-seoul/)도 아직 Terraform 구현이 없는 계획 디렉터리입니다.
[`infra/README.md`](../../../README.md)의 저비용 AWS 목표와, 현재 온프렘 Docker Compose 운영을
혼동하지 않습니다. 실제 운영의 정본은 [배포 티어 계약](../../../../docs/operations/pipeline-tiers.md)과
[백업 런북](../../../../docs/operations/backup.md)입니다.

현재 측정값으로 아래 조건 중 무엇이 충족됐는지 검토한 뒤, 필요한 컴포넌트부터 전환합니다.
트래픽 수치나 월 비용 상한을 이 문서에서 임의 확정하지 않습니다.

- CPU·메모리·DB 연결·응답 지연이 운영 목표를 반복해서 벗어나 단일 호스트 증설만으로 해결되지 않는다.
- 호스트 장애나 유지보수 중단이 허용 범위를 넘어서 여러 가용 영역과 복구 자동화가 필요하다.
- DB·Redis·백업을 직접 운영하는 부담이 관리형 서비스의 추가 비용보다 커진다.
- 비동기 작업의 적체·유실 방지·재처리 요구가 생겨 durable queue와 실제 consumer 구현이 필요하다.

## 컴포넌트 매핑

| 역할 | 저비용 목표 / 현재 Compose 기준 | Growth 목표 | 전환 전에 확인할 것 |
|---|---|---|---|
| DB | 단일 PostgreSQL 컨테이너 | RDS for PostgreSQL | 확장·버전 호환, TLS, 백업·복원, 연결 풀, Multi-AZ 구성 선택 |
| 실행 | 단일 EC2/Lightsail 목표 / 현재 온프렘 Compose | ECS 서비스와 Fargate task | API·web·worker 분리, 고정 이미지, 시크릿 전달, readiness, 점진 교체 |
| 카운터·캐시 | 로컬 in-memory 또는 Redis 컨테이너 | ElastiCache의 호환 Redis 계열 엔진 | rate-limit Lua·TTL·오류 시 거부, TLS·인증·failover 동작 |
| 작업 큐 | worker 스텁 | SQS와 실제 worker consumer | enqueue·ack·중복 처리·재처리·dead-letter queue 구현 및 검증 |
| HTTP 진입점 | Caddy / 저비용 AWS의 공개 진입점 | ALB와 host별 target group | 공개·앱·레지스트리 호스트 분리, HTTPS, health check, trusted proxy 경계 |
| HTTP 방어 | 앱 rate limit·입력 검증 | ALB에 연결한 AWS WAF | 규칙의 오탐·본문 크기·업로드 영향, 앱 인가와 입력 검증 유지 |
| 관측 | 컨테이너 로그·상태 점검 | CloudWatch 로그·지표·경보 | 민감값 레닥션, 보관 기간, 경보 수신·비용, 복구 실증 |

`RegistryWorker`는 현재 idle 스텁입니다. SQS를 만들거나 환경변수만 바꿔도 작업 처리가 전환되지는 않습니다.
큐 consumer는 별도 구현이 필요합니다. ElastiCache도 기존 Redis 클라이언트와의 호환 검증이 선행되어야 합니다.

이슈의 ECS/App Runner 선택지 중 신규 구성은 ECS를 기준으로 설명합니다.
AWS는 App Runner의 신규 고객 수용을 중단했으며, 기존 고객은 계속 사용할 수 있다고 안내합니다.
계정의 기존 사용 자격이나 서울 리전의 특정 기능 가용성을 이 문서가 증명하지 않습니다.
관련 공식 문서는 아래에 링크했습니다.

## 목표 토폴로지

아래 선은 향후 연결 설계이며 현재 동작이나 프로비저닝의 증거가 아닙니다.
기존 객체의 키·체크섬·접근 정책은 보존하고, S3/MinIO 객체 이동은 DB 컷오버와 별도로 검증합니다.

```mermaid
flowchart TD
  Client[클라이언트] --> ALB[ALB · HTTPS · host 라우팅]
  WAF[AWS WAF] -. 보호 .-> ALB
  ALB --> Web[ECS Fargate · web]
  ALB --> API[ECS Fargate · RegistryAPI]
  Web --> API
  API --> DB[RDS PostgreSQL · private subnet]
  API --> Cache[ElastiCache · private subnet]
  API -. 향후 enqueue .-> Queue[SQS]
  Queue -. 향후 consumer .-> Worker[ECS Fargate · worker]
  API --> Objects[S3 · 아티팩트 및 백업]
  Worker -. 향후 작업 .-> DB
  API --> CW[CloudWatch · 레닥션된 로그와 지표]
  Web --> CW
  Worker --> CW
```

DB·캐시는 인터넷에 직접 노출하지 않고, task에서 필요한 대상만 접근하는 네트워크를 설계합니다.
VPC·서브넷·보안 그룹·IAM·인증서·DNS·시크릿 보관과 Terraform state 보호·잠금은 리소스 구현 전 필수 설계입니다.
NAT와 VPC endpoint 중 어떤 경로가 필요한지도 outbound 정책·서비스 접근·비용을 함께 평가합니다.
이 스켈레톤은 이들 리소스를 생성하거나 기존 Caddy를 교체하지 않습니다.

## 비용·운영 트레이드오프

| 축 | 저비용 단일 호스트 | Growth 관리형 서비스 |
|---|---|---|
| 비용 | 작은 고정 용량으로 시작하기 쉽다 | DB·캐시·task·ALB·WAF·로그·전송 비용이 각각 발생한다 |
| 운영 부담 | 패치·용량·백업·복구를 직접 관리한다 | 서비스 운영 부담은 줄지만 IAM·네트워크·서비스별 경보 관리가 늘어난다 |
| 확장성 | 호스트 자원을 공유하며 수직 확장에 의존한다 | API·web·worker 용량과 DB·캐시를 분리해서 조정한다 |
| 가용성 | 호스트 장애가 여러 컴포넌트에 영향을 준다 | 여러 AZ와 replica를 실제 구성·검증해야 이점이 생긴다 |

RDS나 ECS를 선택하는 것만으로 고가용성이 보장되지는 않습니다. DB의 Multi-AZ 구성,
task 개수와 AZ 분산, 캐시 failover, 경보·복원 절차를 함께 검증해야 합니다.
가격은 고정 금액을 적지 않고 서울 리전의 실제 용량·AZ·스토리지·로그 보관·전송·NAT 또는 endpoint를
포함해 산정합니다. 전환 중 구·신 스택을 함께 유지하는 비용도 포함합니다.

## 적용 범위와 다음 단계

로컬 구문 검증은 `terraform fmt -check`, `terraform init -backend=false`, `terraform validate`로 합니다.
빈 스켈레톤의 검증 성공은 AWS 권한·용량·연결·가용성이나 실제 배포 성공을 뜻하지 않습니다.
Terraform CLI가 이미 준비된 격리 환경에서 검증하며 호스트에 패키지를 자동 설치하지 않습니다.

후속 #127에서 데이터 동기화, 쓰기 중단 경계, 객체·DB 무결성 대조, 전환·복귀 조건을 정합니다.
현행 배포 스크립트가 ECS를 배포한다고 가정하지 않습니다. 실제 Terraform provider/version 잠금,
리소스·정책·배포 경로 구현은 별도 검토 대상이며, **apply·IAM·DNS·시크릿 대상/권한 변경은 직접 승인 범위**를 따릅니다.
Phase 14 종료 전 이 문서로 운영 구성을 바꾸지 않습니다.

## 공식 근거

2026-10-15 KST 조회. 발행자는 AWS 또는 HashiCorp이며 아래는 영어 정본입니다.
문서의 설정·마이그레이션 예제는 실행 권한의 근거로 사용하지 않았습니다.

- [RDS 개요](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/) · [Multi-AZ 구성](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/Concepts.MultiAZ.html)
- [ECS 개요](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/Welcome.html) · [App Runner 가용성 변경](https://docs.aws.amazon.com/apprunner/latest/dg/apprunner-availability-change.html)
- [ElastiCache 개요](https://docs.aws.amazon.com/AmazonElastiCache/latest/dg/WhatIs.html) · [SQS 개요](https://docs.aws.amazon.com/AWSSimpleQueueService/latest/SQSDeveloperGuide/welcome.html)
- [ALB 개요](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/introduction.html) · [AWS WAF 개요](https://docs.aws.amazon.com/waf/latest/developerguide/what-is-aws-waf.html)
- [AWS 서비스의 CloudWatch 지표](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/aws-services-cloudwatch-metrics.html)
- [Terraform locals](https://developer.hashicorp.com/terraform/language/values/locals) · [validate](https://developer.hashicorp.com/terraform/cli/commands/validate)
