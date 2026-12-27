# 운영 기능별 검증 근거

[#606](https://github.com/object-so/swiftregistry-io/issues/606)의 검증 범위를 기록한다. 초기 코드·CI 기준은 v0.18.2 `2902b0751f281eaa3ecb6ab6651a068f35bf3153`이다. 운영 정책과 실제 운영에서 확인한 범위는 따로 기록한다.

| 항목 | 현재 근거 | 운영 수용에 필요한 근거 |
| --- | --- | --- |
| 조직 한도와 계량 | [v0.18.2 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/46305098773/job/141478615176)에서 패키지 등록 한도와 감사, 조직별 월 한도와 반올림, 중복 웹훅 방지, 사용료 승인 및 공급사 대사를 검증했다. | 청구 담당자가 #585 기준의 시험 거래와 오차·계량 지연을 확인한다. 한도 응답과 알림 임계값, 민감 오류의 통보 채널은 미확정이다. |
| 작업 스케줄러 | `ScheduledJob.swift`는 잠금과 `run`을 트랜잭션에서 수행한 뒤 `afterRun`을 호출한다. 같은 CI에서 스케줄러 동시 잠금 1건 취득과 결제 전 선택 커밋을 검증했다. | 운영 담당자가 작업 지연, 발행·미러의 중단 상태, 권한 회수 후 실행 차단과 재처리 결과를 작업별로 대조한다. |
| 미러·가져오기 | [공용 Linux X64 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47758168333/job/146446700828)에서 미러 API·DB 시험 29건이 통과했다. CLI는 로컬 `mirrors.json`을 병합하고 MCP `import-request`는 조직 프로필을 저장한다. [기존 도구 범위](https://github.com/object-so/swiftregistry-io/issues/392) | 현재 Worker에는 upstream 패키지를 가져오는 작업 등록이 없다. 저장 결과로 네트워크 요청, 아카이브 검사, 아티팩트 저장 또는 장애·재시도 동작을 판단할 수 없다. upstream 자동 수집은 2026-12-23에 채택하지 않기로 확정했고 수동 CLI 미러가 정식 경로다([s18 계획](../s18-closeout/plan.md)). 운영 조직에서의 프로필·진단 검증은 계속 추적한다. |
| 백업·복원 | [복원 절차](../operations/disaster-recovery.md)와 `scripts/restore-drill.sh`가 있다. [#124](https://github.com/object-so/swiftregistry-io/issues/124)는 열려 있다. | 백업과 격리 대상을 확인한 뒤 실제 복원한다. 원본 보존, 무결성, 역할·키, 시간이 일치하는지 검증한다. RPO와 RTO는 운영 책임자가 정한다. |
| 검색 성능 | `SearchDBTests.testSearchPerformanceExplainAndP95`는 `RUN_DB_INTEGRATION_TESTS=1`, `RUN_SEARCH_PERF=1` 및 전용 PostgreSQL을 요구한다. v0.18.2 CI에서 이 테스트는 skip됐다. | 패키지 10,000개와 버전 100,000개의 기존 시험으로 기준값을 얻는다. 운영 성능 판정은 부하·동시성·장비·캐시 조건과 임계값을 정한 뒤 다시 수행한다. |
| Enterprise·SCIM | [서명된 v0.19.1의 독립 Enterprise Compose 설치](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7482474604)에서 이미지 digest, 초기 기동, 결제 비활성, 스모크 26건을 검증했다. | 승인된 Enterprise 게이트웨이의 외부 요청 통제와 실제 IdP 권한 회수·SCIM 수명 주기는 남아 있다. [호스트 전환](https://github.com/object-so/swiftregistry-io/issues/587) |
| 격리·복원 | [#595 HTTP 시험](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7266338462)은 목록 제외, 상세·manifest·ZIP 차단 및 복원을 확인했다. | 중간 캐시, 새 SwiftPM 캐시, 서명 URL 만료와 기존 사본은 `scripts/test-release-quarantine.py`가 격리 환경에서 확인했다([수용 원장](acceptance-ledger.md#598-605-606-607-시험-id)의 `SR-OPS-606-QUARANTINE-CACHE-WT-03`). 운영 Caddy와 CDN, 자체 TTL을 쓰는 캐시는 미확인이다. |

측정 기록에는 커밋, 날짜, 도구와 데이터 버전, 동시성, 캐시 상태, 실행·실패·skip 수, 자원 회수 결과를 남긴다. 운영 설정과 데이터가 바뀌거나 승인된 정책이 달라지면 해당 시험을 다시 실행한다.

## 검증 근거를 다시 확인하는 조건

각 결과는 실행한 입력에 적용한다. 실행 날짜는 원 기록을 따르며 스캐너의 DB 시각은 UTC다. 표의 담당 역할은 확인과 인계 범위를 나타낸다. 경보 수신 채널과 정책 임계값은 승인 기록에서 확인한다.

| 범위와 담당 역할 | 확인한 근거와 적용 조건 | 다시 확인할 때와 복구 판정 |
| --- | --- | --- |
| MinIO 이미지 스캔 · 보안 운영 | 2026-12-06, `d3aa4b8`의 Trivy 0.75.0과 DB 스키마 2로 후보 이미지를 검사했다. DB 갱신 07:04:57, 다운로드 11:56:24, 다음 갱신 예정 2026-12-07 07:04:57이었다. 기록은 이 이미지와 DB에 적용된다. [스캔 로그](https://github.com/object-so/swiftregistry-io/actions/runs/47644054067/job/146069163362) | 이미지, 스캐너, 스캔 범위 또는 승인 정책이 바뀌면 다시 검사한다. DB 시각을 확인할 수 없거나 다음 갱신 예정 시각이 지났으면 최신 DB로 검증한 결과를 확보한다. 보안 운영은 이전 실행 ID와 대상, DB 시각을 보존한다. 새 실행에서 대상·DB·보고서 범위와 기존 검사 조건을 확인한다. [승급 절차](../operations/pipeline-tiers.md) |
| 발행 신뢰 정책 · 보안·릴리스 운영 | 2026-12-06, 스캔 기록과 [발행 신뢰 정책](publishing-trust-policy.md)의 범위를 대조했다. 이미지 스캔의 성공은 고객 패키지의 OIDC 인가·provenance·SBOM 수용으로 집계하지 않는다. [정책 추적 #602](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7456834221) | 승인된 정책, token issuer, 증명 형식 또는 검증 도구가 바뀌면 해당 정책의 허용·거부와 감사 기록을 다시 확인한다. 정책 활성화와 실제 발행의 수용은 #602에서 관리한다. |
| 백업과 복원 · 백업 운영 | 2026-12-04, `a4a1288`의 복원 도구를 격리 PostgreSQL 16 ARM64와 시험용 MinIO에서 실행했다. DB 행 1개와 객체 1개를 복원했고 무결성 불일치 0건이었다. 같은 크기의 손상 객체는 거부했다. [격리 복원 #124](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7401924200) | 백업 형식, DB·스토리지 버전, 키·권한 또는 복원 대상이 바뀌면 격리 복원을 반복한다. [백업 알림과 복구 런북](../operations/runbook.md#백업과-복구)에 따라 실패를 확인하고 원본을 보존한다. 복구 완료는 객체·행 무결성, 복원 환경의 권한과 서비스 확인으로 판정한다. 운영 RPO/RTO는 운영 기준이 승인된 뒤 측정한다. |
| 검색 성능 · 레지스트리 운영 | 2026-12-04, `11d5a1f`의 워밍 캐시 측정은 공개 패키지 10,000개, 버전 100,000개 및 동시성 1·4에 적용된다. HTTP p95는 각각 857.9ms, 858.7ms였다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7390792170) | 쿼리·인덱스·데이터 분포·런타임 또는 부하가 바뀌면 같은 조건의 재측정과 변경 조건을 각각 기록한다. 운영 임계값과 알림은 결정 대기다. 승인 기준을 넘긴 경우 변경 전후의 응답, 페이지 일관성과 같은 부하에서의 p95를 확인한다. |

## 예약 작업의 커밋과 외부 호출

| 작업 | 트랜잭션 경계와 검증 | 운영 적용 |
| --- | --- | --- |
| 결제·발행 | `7b29bcf`에서 DB 선점 이후 결제와 스토리지 I/O를 실행한다. 개발 CI의 동시 잠금, 커밋 후 결제, 주문 재시도, 발행 권한 회수, 정체 및 재시도 한도 시험 6건이 통과했다. [#606 경계 대조](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7381897151) | v0.19.1 수용과 실제 결제 대사는 따로 추적한다. |
| OSV | 후속 후보는 DB 작업 선점의 유효 기간을 확인한 뒤 외부 조회를 시작한다. 각 릴리스의 결과를 별도 트랜잭션으로 저장하며 이전 실행자는 만료된 선점으로 쓸 수 없다. 실패한 릴리스의 기존 결과와 확인 시각을 보존한다. [격리 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7382516867) | 후속 후보의 기능이다. |
| 웹훅·메일 | 후속 후보에서 최신 설정과 권한을 확인한 뒤 전송 시도를 커밋한다. 외부 전송 결과는 별도로 저장한다. 웹훅 재시도에는 같은 전송 ID를 사용하며, 메일 제공자의 응답이 유실되면 재전송될 수 있다. [전송·마이그레이션 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7383044993) | 후속 후보의 기능이다. 통합 CI와 운영 전송을 확인한다. |

원래 코드에서 OSV·웹훅·메일의 커밋 순서 위반을 각각 재현했다. 후속 후보의 PostgreSQL 시험 13건은 통과했으며, 운영 적용 여부는 배포된 SHA로 판정한다.

Linux X64의 수정 후보 `11d5a1f`에서 기존 행을 보존하는 임대 마이그레이션, OSV·알림의 커밋 이후 외부 호출, 경합과 재시도를 확인했다. [통합 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7387877979)

격리 PostgreSQL에서 v0.19.1 워커는 후보 워커의 작업 임대가 정리된 뒤 다시 작업을 완료했다. 미완료 임대가 남은 경우 이전 워커는 해당 주기의 행을 조회한 뒤 처리하지 않았다. 후속 배포 컨트롤러 후보는 첫 임대 도입을 되돌리기 전에 새 워커를 중단하고 읽기 전용 조회로 미완료 임대를 확인한다. 조회 실패나 미완료 임대가 있으면 이전 워커를 재기동하지 않고 복구 기록을 보존한다. 만료 임대의 외부 호출 결과는 복구 전에 대사한다. [두 버전 워커 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7389182697) · [격리 Compose 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7389456640)

## 검색 성능 기준 측정

2026-11-30, develop `c96ff95cd7dd1ba78db2584d3edf96b83024c3f7`의 소스를 격리 Linux ARM64에서 실행했다. Docker VM에는 논리 CPU 14개와 메모리 약 7.75 GiB가 할당됐다. Swift 6.1과 PostgreSQL 17을 사용했으며 운영 데이터는 쓰지 않았다.

공개 패키지 10,000개와 버전 100,000개를 만들었다. `EXPLAIN (ANALYZE, BUFFERS)` 직후 같은 검색을 순차 30회 수행했다. 쿼리는 `networking`, 첫 페이지 20건이다. EXPLAIN 실행은 1,102.0ms, 검색 호출 p95는 1,145.0ms였다. 캐시를 비운 실행과 동시 부하는 이 측정에 포함되지 않았다. XCTest 1건 통과, 실패·skip 0건, 종료 코드 0. 컨테이너, 전용 DB와 Docker 네트워크를 회수했다. 운영 성능 SLO 판정은 남아 있다.

2026-12-04, 후보 `11d5a1f`의 기존 데이터 생성 시험에 루프백 HTTP 계측을 추가했다. 공개 패키지 10,000개와 버전 100,000개에서 같은 `networking` 검색의 첫 20건을 측정했다. 실행 환경은 Apple Swift 6.4.2/macOS ARM64와 격리 PostgreSQL 16/Linux ARM64다. 캐시를 워밍한 상태에서 모든 HTTP 요청이 200을 반환했고 총 10,000건과 페이지 20건을 확인했다.

| 실행 방식 | 표본 | p50 | p95 |
| --- | ---: | ---: | ---: |
| HTTP 순차 | 30 | 795.3ms | 857.9ms |
| HTTP 동시성 4 | 32 | 837.2ms | 858.7ms |
| 직접 DB 검색 | 30 | — | 873.6ms |

XCTest 1건이 통과했고 임시 소스와 컨테이너를 회수했다. 앞선 Swift 6.1/PostgreSQL 17 실행과 환경이 다르다. 운영 부하·콜드 캐시 기준과 SLO는 별도로 정한다. [HTTP 측정 기록](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7390792170)

## 배포 환경 파일의 이전 버전

2026-12-27 [#627](https://github.com/object-so/swiftregistry-io/issues/627)의 세 번째 선택지인 운영 전환 보류를 채택했다.
[현행 호스트 유지 결정](../p2-host-org/infra-transition.md#현행-호스트-유지-결정)에 따라 환경 파일을 새로 보관하거나 기존 백업 정책을 변경하지 않는다.
격리 시험은 조회 실패 시 기동 중단을 다룬다. 운영 보관소에서 이전 버전을 복원하고 마지막 성공 배포와 일치하는지 확인하는 작업은 남아 있다.

2026-11-30 운영 호스트에서 배포 환경 파일과 데이터 백업 설정이 각각 권한 0600인 일반 파일임을 확인했다. 파일 내용과 시크릿 값은 읽지 않았다. 일반 파일의 존재와 권한만으로 이전 배포에 사용한 버전을 확인할 수 없다.

[데이터 백업 런북](../operations/backup.md)은 기존 S3 버킷의 버전 관리를 설명한다. 현재 백업 범위는 DB와 아티팩트이며, 배포 환경 파일의 이전 버전과 배포 체크포인트가 연결됐다는 근거는 없다. 이 저장소를 환경 파일에 쓰려면 접근 주체와 권한 범위, 암호화, 읽을 수 있는 버전 참조, 보존 기간을 승인해야 한다. 환경 파일을 업로드하거나 운영 롤백을 실행하지 않았다. [#587](https://github.com/object-so/swiftregistry-io/issues/587)

## SwiftPM 발행·소비 실패 시 복구

아래 결과는 Linux SwiftPM 6.1.3과 격리 HTTPS 레지스트리에서 확인했다. 이미 해석된 작업공간에는 잠금 파일과 검증을 마친 의존성 소스가 있다. 새 작업공간은 빈 캐시로 실행했다.

| 상황 | 이미 해석된 작업공간 | 새 작업공간 또는 발행 요청 | 복구와 재시도 |
| --- | --- | --- | --- |
| 토큰 만료·회수 | 잠금 버전으로 재빌드했다. | 비공개 검색은 비었고 새 해석은 실패했다. | 조직의 유효한 읽기 자격으로 같은 레지스트리와 버전을 다시 해석한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7368668163) |
| 조직 저장 한도 | 이미 발행된 버전의 소스로 빌드했다. | 기존 릴리스는 새 작업공간에서도 받을 수 있었다. 한도를 넘는 새 발행은 비동기 접수 뒤 상태 URL에서 403이었다. | 요청한 조직의 저장량과 한도를 확인한다. 작업 상태에서 거부를 확인하고 한도 여유를 확보한 뒤 새 발행을 재시도한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7374447022) |
| 서명 루트 신뢰 실패 | 이전에 검증하고 저장한 소스로 빌드했고 잠금 파일의 바이트가 유지됐다. | 새 해석은 미신뢰 서명자 오류로 중단됐다. | 팀에서 승인한 신뢰 루트와 기대 발행자를 확인한다. 신뢰가 복구된 뒤 같은 버전의 ZIP 체크섬과 소비 빌드를 확인한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7375778103) |
| ZIP 전송 중단 | 기존 소스로 재빌드했으며 아카이브를 다시 요청하지 않았다. | 새 해석은 실패했고 잠금 파일이 생성되지 않았다. | 전송 경로가 복구되면 같은 작업공간에서 같은 버전을 다시 해석한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7374447022) |
| 레지스트리 중단 | 소스까지 해석한 작업공간은 잠금 버전으로 재빌드했다. | 새 해석은 연결 실패로 중단됐다. | 기존 잠금 파일을 보존한다. 레지스트리 가용성이 복구된 뒤 같은 버전으로 다시 해석한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/599#issuecomment-7359039603) |

재시도해도 같은 오류가 발생하면 발생 시각(UTC), 패키지 ID·버전, SwiftPM 버전과 오류 종류를 지원 담당자에게 전달한다. 서명 오류에는 승인한 발행자와 신뢰 루트의 공개 식별 정보를 함께 확인한다. 이전에 해석된 소스가 로컬에 있는지 확인한 뒤 장애 중 빌드 가능 여부를 판단한다.

## 저장소 준비 상태의 장애와 복구

- 2026-12-07, 수정 커밋 `c9c3788`의 Swift 6.4.2 API를 격리 PostgreSQL 17, [Linux AMD64 MinIO 미러](https://github.com/Projekt-Manager-Org/minio-mirror#images)와 실행했다. 처음 `/readyz`는 200을 반환했다.
- `SR-OPS-606-S3-RECOVER-01`은 같은 API 프로세스에서 MinIO를 일시 중지하고 재개하는 절차를 세 번 실행했다. 중지할 때마다 `/readyz`는 2.012~2.013초에 503과 `s3=down`을 반환했고 PostgreSQL과 `/healthz`는 정상 상태를 유지했다. MinIO 재개 후 첫 `/readyz`에서 `s3=ok`와 HTTP 200이 돌아왔다. 첫 응답까지 0.010~0.012초가 걸렸다. 시험 컨테이너와 네트워크, API 프로세스를 회수했다.
- 운영자는 `/readyz`가 503일 때 검사별 상태로 저장소 장애를 식별하고, 저장소 처리 재개 뒤 `s3=ok`와 HTTP 200을 확인한다. 저장소·프록시·준비 확인 구성이 바뀌면 정상→중단→복구를 다시 실행한다. 이 실행은 내부 S3 준비 확인을 다룬다. [별도 Linux 시험](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7471191112)에 외부 서명 경로와 ZIP 무결성의 근거가 있다. 운영 경보의 수신·접수와 장애 복구 시간은 운영 환경에서 확인한다.

## 2026-12-07 이후 확인한 범위

- [승급 후보 `9edaf8d`의 공용 Linux X64 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47758168333/job/146446700828)에서 예약 작업 관련 시험 12건이 실행됐다. DB 잠금, 커밋 후 OSV·웹훅·메일 호출, 임대 교체와 기존 작업 기록 보존, 주문 재시도, 발행 권한 회수 후 재검사, 발행 중단·재개 및 재시도 한도 회수를 검증했다. 운영 워커의 경보 수신과 실제 외부 처리는 운영 승급 뒤 확인한다.
- [결합 후보의 전체 Linux 서버 실행](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7475986797) 뒤 [현재 결합 후보까지](https://github.com/object-so/swiftregistry-io/compare/4411d79a65bb31189458b5d6ece907bef608ca50...9ea4e19d93b2c3237b35c0139985023adb205892) 작업 스케줄러와 예약 작업의 구현 파일은 동일하다. 공급망 스캐너 시험 변경은 [격리 X64 재검증](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7478927524) 근거에 연결한다.
- [승인 릴리스의 독립 Enterprise 설치](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7482474604)에서 DB·Redis·MinIO 준비와 HTTPS 아티팩트 라우팅을 다시 확인했다. 고객 DNS와 공인 인증서, 운영 경보·RPO/RTO는 별도 수용 조건이다.
- 격리 이미지 스캔은 [서버](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7481473600), [웹](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7481641575), [잠금 파일](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7480260859)의 검사일·Trivy DB 시각·검사 범위를 기록했다. 발행 정책에 쓰는 [서명 OSV 스냅샷](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7477310654)은 별도 자료이며, [만료·경보 대기열·복구 시험](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7477684054)과 운영 메일 수신을 구분한다.
