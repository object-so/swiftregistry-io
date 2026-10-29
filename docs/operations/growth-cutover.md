# Growth 전환·복귀 런북

이 문서는 #127의 **미실행 절차**입니다. 아키텍처는 [#126](https://github.com/object-so/swiftregistry-io/issues/126),
현재 운영 계약은 [배포 티어](pipeline-tiers.md), 백업은 [백업·복구](backup.md)를 따릅니다.
현재 온프렘 Compose에서 RDS/ECS/S3/ElastiCache/SQS로의 실제 이전, 전환 자동화, 무중단·무손실 실증은 없습니다.
`cheap-seoul`은 AWS 저비용 목표를 가리키며 현재 운영이 EC2에 있다는 뜻이 아닙니다.

**준비가 안 된 gate는 NO-GO입니다.** 이 문서가 IAM·DNS·시크릿 대상 변경, Terraform apply,
운영 DB 복원·덮어쓰기·삭제를 승인하지 않습니다. 실행자는 이미 부여된 위임과 실제 권한 범위에서
정확한 대상·변경 범위를 확인하고 근거·영향·복귀 방법을 기록한 뒤 기존 관리자 경로로 실행합니다.
이 문서나 에이전트의 기록이 사람의 공식 승인을 대신하지 않으며, 실제 권한·자격 증명·고객 정보와
비용 제한·현재 SHA 기술 gate를 만들어내거나 우회하지 않습니다. 위임을 다른 작업이나 고객의 승인으로
확대하지 않으며, 위임이 없는 변경에는 해당 운영자의 권한과 필요한 공식 승인 절차를 따릅니다.
호스트 도구 설치·초기화는 전환 절차에 포함하지 않습니다.

## 사전 점검 — G0

- [ ] 대상은 서울 리전이며 계정·리소스·이전 방향을 별도 보호된 실행 기록으로 확정했다.
- [ ] 소유자와 실행자, 작업 창·허용 쓰기 중단 시간·RPO/RTO 목표, 중단 결정권자를 확정했다.
- [ ] 배포 태그·정확한 SHA·해당 main push `ci-success`, 이전 서비스 SHA와 복귀 이미지를 확보했다.
- [ ] Terraform 리소스·네트워크·IAM·시크릿·state 보호·배포 경로가 구현·검토됐다. 스켈레톤만으로 진행하지 않는다.
- [ ] RDS/Redis/S3에 대한 TLS·권한·연결·용량·백업과 대상 앱의 실제 동작을 격리 환경에서 검증했다.
- [ ] 모든 쓰기 경로의 차단·drain과 이전 앱의 재접속 차단을 검증했다. HTTP만 막는 것으로 끝내지 않는다.
- [ ] 구·신 환경을 함께 유지할 디스크·스토리지·비용과 보호된 복구 지점이 확보됐다.
- [ ] 아티팩트가 있는 백업을 복구하고 전수 내용 대조했다. #377 같은 미해결 실증을 완료로 간주하지 않는다.
- [ ] owner가 시크릿 보관본을 복원할 수 있다. `TOKEN_HASH_PEPPER` 등 기존 식별 의미는 전환 중 보존한다.

작업 기록에는 실행 시각(UTC), 역할, 승인 범위·참조, 코드·이미지 SHA, 백업 식별자,
검증 결과·실패·판정만 남깁니다. 시크릿 값·접속 문자열·내부 주소는 GitHub에 적지 않습니다.
아래 각 gate의 시각을 기록해 실제 쓰기 중단 시간과 복구 시간을 측정합니다. 목표치를 실측치로 보고하지 않습니다.

## 저장소별 이전과 검증

| 대상 | 이전 순서와 방법 | 진행 조건 |
|---|---|---|
| PostgreSQL | 사전 복원 리허설 → 전체 쓰기 차단·drain → 최종 custom dump → 빈 RDS DB에 복원 → 무결성 대조 | 정확한 테이블 집합·각 행 수·키/제약·migration 이력·sequence/identity 및 앱 조회 일치 |
| 객체 | 사전 비삭제 복사 → 쓰기·GC 차단 뒤 최종 복사 → DB 참조 전수 대조 → 다운로드 경로 검증 | 키·크기·SHA256 일치, 빠진 참조0, public/private·서명 URL·거부·만료 동작 일치 |
| 캐시·카운터 | consumer가 구 Redis에서 분리됐음을 확인 → 호환 ElastiCache 연결·TLS/인증·Lua·TTL·실패 동작 검증 → 단일 대상 사용 | 기존 카운터를 임의 삭제하지 않음; 전환 시 카운터 초기화/창 보존 정책을 사전 확정 |
| 큐 | 실제 producer/consumer 구현 확인 → enqueue 차단 → 진행 작업 drain·미처리 식별자 기록 → 대상 큐와 consumer 검증 → 재개 | 재시도·중복 수신 멱등성·dead-letter 처리·누락/중복 작업 대조; 두 consumer가 같은 작업을 동시 확정하지 않음 |

현재 `RegistryWorker`의 기본 run 루프에는 일반 큐 consumer가 없습니다. SQS 리소스나 환경변수만으로
작업이 이전되지 않습니다. 실제 queue가 없다면 `해당 없음 — SQS producer/consumer 미구현`으로 기록합니다.
별도 once-only `gc` 명령과 운영 GC wrapper는 이미 구현되어 있으므로 큐 해당 없음이 GC fence·drain 제외를
뜻하지 않습니다. 이미 SQS 전환을 마쳤다고 표시하지 않습니다.
세션·토큰·정책 같은 권위 데이터가 캐시에 새로 들어갔다면 캐시를 버리고 재생성할 수 있다고 가정하지 말고
데이터 목록·이전·대조에 추가합니다. rate-limit 카운터도 보안 동작이므로 무조건 빈 캐시로 초기화하지 않습니다.

### PostgreSQL 기본 경로

현행 Compose는 고정 PostgreSQL 16 이미지를 사용합니다. 대상 RDS engine과 확장·collation·role·TLS 지원,
덤프/복원 도구 버전을 사전 대조하며 이 작업에 메이저 업그레이드를 섞지 않습니다.
`pg_dump`는 단일 DB의 일관된 snapshot이지만 이후 쓰기를 포함하지 않으므로 **최종 덤프 전 쓰기 차단**이 필요합니다.
role 등 cluster 전역 객체는 덤프에 모두 포함되지 않으며 RDS superuser 권한을 가정하지 않습니다.
대상 owner·최소 권한은 별도로 준비하고, 복원 오류·경고를 판정한 뒤 앱이 필요한 권한을 실제 검증합니다.

기본 경로는 검증된 `pg_dump -Fc`와 빈 대상 DB의 `pg_restore`입니다.
보호된 파일로 전달하고 실패 즉시 중단합니다. 기존 운영 DB에 `--clean`을 적용하거나 실패한 대상에 그대로 덧씌우지 않습니다.
부분 실패한 대상은 서비스에 연결하지 않고, 승인된 격리 대상에서 복원부터 다시 검증합니다.
행 수 일치만으로 내용 일치를 단정하지 않습니다. 핵심 레코드의 키·값·외래키와 모든 아티팩트 참조·크기·체크섬을 대조하고
새 삽입이 기존 sequence/identity와 충돌하지 않는지도 리허설에서 확인합니다.

중단 시간이 목표를 넘으면 실행 중 임의로 논리 복제로 바꾸지 않습니다.
별도 리허설·승인으로 initial copy/CDC와 최종 write fence·LSN catch-up을 검증한 뒤 대안으로 선택합니다.
논리 복제에는 DDL·sequence·large object 등 제약이 있으므로 별도 동기화와 검증이 필요합니다.
slot의 WAL 보유·디스크 증가, 대상 schema·replica identity·복제 권한과 RDS parameter/reboot 필요 여부도 확인합니다.
단순 `lag=0` 한 번으로 전체 상태가 같다고 판정하지 않습니다.

### 기존 백업·복구 스크립트와의 계약

- [`backup-prod.sh`](../../scripts/backup-prod.sh)는 **DB 덤프 먼저, 객체의 비삭제 복사 나중** 순서이며
  모두 끝난 뒤 `last-success.json`에 덤프 키·크기를 씁니다. 이 순서를 뒤집지 않습니다.
- [`restore-drill.sh`](../../scripts/restore-drill.sh)는 백업을 임시 DB/MinIO에 복원하는 도구입니다.
  **운영 RDS로 복원하는 도구가 아니며**, 인자에 RDS 주소를 넣어 전환 도구처럼 사용하지 않습니다.
- 현재 drill은 복원 테이블별 행 수와 live 행 수를 출력하지만 **live와의 일치를 강제하지 않습니다**.
  컷오버 시점의 고정된 원본 목록·행 수와 별도로 비교해야 합니다.
- 내용 체크섬은 기본 최대 200개입니다. 전수 검증은 `DRILL_CHECKSUM_LIMIT=0`으로 구분해 실행하고
  참조 행 수·확인 수·누락·불일치를 기록합니다. 빈 백업 성공은 아티팩트 복구 실증이 아닙니다.
- 현재 스크립트는 Compose 컨테이너의 설정·이미지를 찾습니다. RDS/S3 전환 후에도 자동으로 백업된다고
  가정하지 않습니다. 대상의 백업·실패 감시·격리 복원을 검증하기 전 기존 보호를 종료하지 않습니다.

## 컷오버 타임라인

```mermaid
sequenceDiagram
  participant O as 실행자
  participant B as 기존 앱·DB·객체
  participant G as Growth 앱·RDS·S3
  participant E as DNS·CloudFront·ALB
  O->>G: G0 통과 · 사전 복원과 읽기 검증
  O->>B: G1 모든 writer·GC 차단 및 drain
  B->>G: 최종 DB 덤프/복원 후 객체 최종 복사
  O->>G: G2 전수 무결성·순수 health/readiness·경로 대조
  O->>E: 승인된 경로 변경 · 양쪽 쓰기 차단 유지
  O->>E: 전파·캐시·잔존 연결과 host별 경로 확인
  O->>G: G3 새 환경만 writer 허용 · 첫 쓰기 시각 기록
  O->>G: G4 사후 검증·백업 복원 확인
  Note over B,G: 첫 새 쓰기 이후 DNS만 되돌리는 복귀는 금지
```

### G1 — 쓰기 중단과 최종 사본

API 발행·yank·토큰/정책/조직 변경·세션/인증·webhook 등 DB writer와 worker·cron·수동 쓰기,
객체 PUT/DELETE·GC를 모두 포함해 차단합니다. 이미 들어온 작업·트랜잭션·업로드를 drain하고
새 연결·우회 경로·이전 task 재시작으로 쓰기가 재개되지 않는지 검증합니다.
이 제어가 구현돼 있지 않으면 NO-GO입니다. 기존 앱의 부분적인 maintenance 화면만으로 통과시키지 않습니다.
최종 덤프 식별자와 쓰기 차단 시각을 고정하고 객체 최종 복사·대조까지 fence를 유지합니다.

### G2 — 읽기 전용 새 환경과 트래픽 경로

복원·무결성·권한 검증 뒤 G2에서는 현재 소스상 앱 권위 저장소를 수정하지 않는 `/healthz`와
`/readyz`, 오프라인 복원 무결성·경로 설정 대조만 수행합니다. `/readyz`는 SELECT 1·Redis PING·
S3 HEAD 및 설정된 공개 다운로드 경로의 signed GET을 점검하며, private 기능·PUT 권한·전체 복구를 증명하지 않습니다.
앱 시작 시 seed·migration·background writer가 없는지도 별도로 확인합니다.

여기서 읽기 전용은 이관 대상 DB·객체·큐와 보안 상태를 의도적으로 바꾸지 않는다는 뜻입니다.
접근 로그·지표 등 관측 데이터는 G2에도 발생할 수 있으므로 레닥션·보관·대조 범위를 별도 기록하며,
모든 시스템의 모든 바이트가 불변이라고 주장하지 않습니다. 반면 token last-used와 필수 감사는 DB 변경이고,
rate-limit 카운터는 보안 상태이므로 단순히 telemetry라는 이름으로 쓰기 경계에서 제외하지 않습니다.

registry의 익명 public GET/HEAD도 rate-limit Redis INCR/EXPIRE를 수행할 수 있습니다. 유효 토큰을 든
public/private 읽기는 token last-used 갱신을 시도하고, 인증된 private 거부는 필수 감사 INSERT를 수행합니다.
따라서 HTTP method만으로 읽기 전용이나 새 쓰기 0건을 판정하지 않습니다. 엄격 DB read-only 상태에서는
필수 감사 저장이 실패해 private 거부가 일반 500이 될 수 있으며, 감사·요청 제한을 끄는 우회는 하지 않습니다.

public 문서·앱·registry의 실제 기능, private 인가·다운로드/서명/범위·거부 검증은 첫 쓰기 경계를 선언한
G3 이후에 수행합니다. 이 기준들을 삭제하지 않습니다. PG·Redis·객체·큐 중 첫 실제 변경이 발생한 뒤에는
DNS만 되돌리는 복귀를 허용하지 않습니다. 새 쓰기 0건을 입증하지 못하면 단순 복귀 경로는 NO-GO입니다.

Route 53 변경 전 기존 레코드·routing policy·TTL과 되돌릴 개정판을 기록합니다.
정해진 권한 범위에서만 대상 alias/가중치를 바꾸며, TTL 감소는 기존 캐시 TTL이 지나기 전에 효력을 가정하지 않습니다.
G2의 변경은 양쪽 writer·일반 기능 트래픽 fence를 유지한 격리 probe용입니다. 새 환경으로 일반 사용자 요청을
허용하거나 가중치를 확대하는 조치는 G3의 첫쓰기 경계 선언 뒤에만 수행합니다.
CloudFront를 경유하는 host는 distribution의 origin·behavior·origin request의 Host·query·헤더 전달,
private/no-store 응답의 캐시 정책·로그 레닥션과 변경 배포 완료를 별도로 확인합니다.
DNS 변경이나 캐시 invalidation 하나가 다른 계층의 설정까지 바꾼다고 가정하지 않습니다.

G2의 블루·그린 경로 대조는 양쪽이 동일한 최종 snapshot이고 쓰기가 차단된 상태에서 격리된 health/readiness
probe만 허용합니다. 쓰기 부작용이 있는 registry·앱 실트래픽의 점진 전환은 G3 이후 단일 권위 대상을 보장하며 수행합니다.
G3 전에는 이전 앱을 모든 공개/직접 경로에서 퇴역시키거나, 동일한 새 권위 저장소를 쓰는 호환 구성을 검증합니다.
DNS 캐시나 keep-alive로 옛 앱에 도달해도 옛 DB로 읽기·쓰기가 진행되면 안 됩니다.
G2에서는 새·기존 private 서명 URL의 origin·TTL·Host/query·경로 설정을 대조합니다. 실제 클라이언트의
private GET/HEAD와 아직 유효한 구 URL의 접근 검증은 G3에서 수행하며, 기존 URL의 만료 전 읽기 경로를 보존합니다.

### G3·G4 — 단일 writer 재개와 사후 점검

G0~G2의 근거가 모두 있고 이전 writer가 막힌 상태에서 G3의 첫 durable 쓰기 경계를 먼저 선언합니다.
새 환경만 쓰기를 허용하고, 허가된 검증 데이터에 대한 통제된 첫 쓰기 요청 직전과 commit 확인 시각을 기록합니다.
그 첫 요청을 포함한 credentialed/private/public 기능 HTTP 검증은 G3에서만 수행합니다.
**새 환경의 첫 성공 쓰기 시각이 단순 복귀 가능 경계의 끝**입니다. 테스트 쓰기뿐 아니라 GET/HEAD에서
발생한 token last-used·필수 감사·rate-limit 카운터 변경도 제외하지 않습니다.

- [ ] public 문서·앱·registry API, publish→메타데이터·아카이브·체크섬, private 인가·다운로드/서명/범위,
  세션·yank·필수 감사, 잘못된 host·listing·관리 경로 거부를 허가된 검증 데이터로 확인했다.
- [ ] 익명에게 private 바이트나 capability query가 노출되지 않았고, 인증된 거부의 필수 감사가 저장됐다.
- [ ] 새 RDS·객체 저장소를 실제 사용하며 옛 DB·Redis·큐로 재접속하지 않는 것을 확인했다.
- [ ] 오류율·지연·카운터·작업 적체/중복·DB/객체 무결성을 사전에 정한 기준으로 확인했다.
- [ ] 새 권위 데이터의 백업·감시·아티팩트 포함 격리 복원과 복구 시간을 확인했다.
- [ ] TTL·서명 URL 수명·잔존 연결을 고려한 관찰 기간과 복귀 지점을 유지했다.

## 복귀 시나리오

| 결정 지점 | 조치 |
|---|---|
| G0/G1 이전 | 변경을 시작하지 않거나 준비만 중단한다. 기존 권위 데이터를 유지한다. |
| G1부터 G3의 첫 쓰기 전, 모든 이관 대상의 새 쓰기 0건이 확인됨 | 양쪽 fence 유지 → 기존 DB/객체 무결성·동결 시점 대조 → 승인된 DNS/CloudFront/라우팅 개정판 복구·전파 확인 → 새 환경 격리 → 기존 writer 하나만 재개한다. |
| 새 쓰기 발생 후 | 양쪽 쓰기를 먼저 막고 drain한다. 새 환경을 권위 원본으로 보존한다. DNS만 옛 DB로 되돌리지 않는다. 새 DB·객체·큐의 delta를 복귀 대상에 옮기는 별도 검증·승인된 역이전 또는 새 환경에서의 복구를 선택한다. |
| 복사·복원·인가·서명·무결성 실패 | 다음 gate로 진행하지 않는다. 원본·백업·실패 근거를 보존하고 위 첫 쓰기 경계에 맞춰 복귀한다. |

새 writer가 만든 데이터의 역이전은 이 문서로 자동 승인되거나 구현되지 않았습니다.
준비되지 않았다면 쓰기를 막은 채 장애 대응으로 전환하고 정해진 결정권자가 부여된 권한 범위에서 판정합니다.
스키마가 달라졌다면 구 코드의 호환성을 별도로 검증합니다. 코드 SHA나 DB 접속 문자열만 되돌리지 않습니다.
구 환경·백업·볼륨·이미지를 자동 삭제하거나 prune하지 않습니다. 종료·보관·삭제는 근거와 승인 범위에 따라 별도로 처리합니다.

## 공식 근거와 검증 한계

2026-10-15 KST 조회. 발행자는 PostgreSQL Global Development Group/AWS, 영어 정본입니다.
현재 Compose의 PostgreSQL 16과 맞춰 버전 16 문서를 기준으로 삼았습니다.
출처의 설정 예제는 실행 권한으로 사용하지 않았으며 실제 RDS·DNS·복제·전환 실증은 수행하지 않았습니다.

- [PostgreSQL 16 pg_dump](https://www.postgresql.org/docs/16/app-pgdump.html) · [pg_restore](https://www.postgresql.org/docs/16/app-pgrestore.html)
- [PostgreSQL 16 논리 복제 제약](https://www.postgresql.org/docs/16/logical-replication-restrictions.html)
- [RDS PostgreSQL 데이터 가져오기](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Procedural.Importing.html)
- [RDS 논리 복제](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/PostgreSQL.Concepts.General.FeatureSupport.LogicalReplication.html)
- [Route 53 가중치 라우팅](https://docs.aws.amazon.com/Route53/latest/DeveloperGuide/routing-policy-weighted.html)
- [CloudFront distribution 설정](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/DownloadDistValuesGeneral.html)
