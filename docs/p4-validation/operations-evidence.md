# 운영 기능별 검증 근거

[#606](https://github.com/object-so/swiftregistry-io/issues/606)의 검증 범위를 기록한다. 코드와 CI 기준은 v0.18.2 `2902b0751f281eaa3ecb6ab6651a068f35bf3153`이다. 운영 정책과 실제 운영에서 확인한 범위는 따로 기록한다.

| 항목 | 현재 근거 | 운영 수용에 필요한 근거 |
| --- | --- | --- |
| 조직 한도와 계량 | [v0.18.2 서버 CI](https://github.com/object-so/swiftregistry-io/actions/runs/46305098773/job/141478615176)에서 패키지 등록 한도와 감사, 조직별 월 한도와 반올림, 중복 웹훅 방지, 사용료 승인 및 공급사 대사를 검증했다. | 청구 담당자가 #585 기준의 시험 거래와 오차·계량 지연을 확인한다. 한도 응답과 알림 임계값, 민감 오류의 통보 채널은 미확정이다. |
| 작업 스케줄러 | `ScheduledJob.swift`는 잠금과 `run`을 트랜잭션에서 수행한 뒤 `afterRun`을 호출한다. 같은 CI에서 스케줄러 동시 잠금 1건 취득과 결제 전 선택 커밋을 검증했다. | 운영 담당자가 작업 지연, 발행·미러의 중단 상태, 권한 회수 후 실행 차단과 재처리 결과를 작업별로 대조한다. |
| 미러·가져오기 | 미러 프로필의 생성과 실제 가져오기를 구분한다. MCP 연결 시험은 합성 관리 API에서 프로필 생성만 확인했다. [#604](https://github.com/object-so/swiftregistry-io/issues/604#issuecomment-7280488624) | 격리 upstream에서 읽기 권한, 실패와 중복, 입력·아카이브 검증, 불변 객체 및 감사 기록을 각각 확인한다. 운영 인증과 장애 알림은 별도 시험이다. |
| 백업·복원 | [복원 절차](../operations/disaster-recovery.md)와 `scripts/restore-drill.sh`가 있다. [#124](https://github.com/object-so/swiftregistry-io/issues/124)는 열려 있다. | 백업과 격리 대상을 확인한 뒤 실제 복원한다. 원본 보존, 무결성, 역할·키, 시간이 일치하는지 검증한다. RPO와 RTO는 운영 책임자가 정한다. |
| 검색 성능 | `SearchDBTests.testSearchPerformanceExplainAndP95`는 `RUN_DB_INTEGRATION_TESTS=1`, `RUN_SEARCH_PERF=1` 및 전용 PostgreSQL을 요구한다. v0.18.2 CI에서 이 테스트는 skip됐다. | 패키지 10,000개와 버전 100,000개의 기존 시험으로 기준값을 얻는다. 운영 성능 판정은 부하·동시성·장비·캐시 조건과 임계값을 정한 뒤 다시 수행한다. |
| Enterprise·SCIM | Enterprise 배포 자료 및 조직 SSO가 있다. SCIM 프로비저닝·회수 실증은 확보하지 못했다. [기능 비교](registry-feature-comparison.md) | 승인된 테스트 게이트웨이의 Linux 배포, IdP와 권한 회수를 별도 확인한다. #125와 #587의 승인·증거에 연결한다. |
| 격리·복원 | [#595 HTTP 시험](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7266338462)은 목록 제외, 상세·manifest·ZIP 차단 및 복원을 확인했다. | [운영 런북](../operations/runbook.md)에 따라 중간 캐시, 새 SwiftPM 캐시, 서명 URL 만료와 기존 사본 범위를 시험한다. |

측정 기록에는 커밋, 날짜, 도구와 데이터 버전, 동시성, 캐시 상태, 실행·실패·skip 수, 자원 회수 결과를 남긴다. 운영 설정과 데이터가 바뀌거나 승인된 정책이 달라지면 해당 시험을 다시 실행한다.

## 검색 성능 기준 측정

2026-11-30, develop `c96ff95cd7dd1ba78db2584d3edf96b83024c3f7`의 소스를 격리 Linux ARM64에서 실행했다. Docker VM에는 논리 CPU 14개와 메모리 약 7.75 GiB가 할당됐다. Swift 6.1과 PostgreSQL 17을 사용했으며 운영 데이터는 쓰지 않았다.

공개 패키지 10,000개와 버전 100,000개를 만들었다. `EXPLAIN (ANALYZE, BUFFERS)` 직후 같은 검색을 순차 30회 수행했다. 쿼리는 `networking`, 첫 페이지 20건이다. EXPLAIN 실행은 1,102.0ms, 검색 호출 p95는 1,145.0ms였다. 캐시를 비운 실행과 동시 부하는 이 측정에 포함되지 않았다. XCTest 1건 통과, 실패·skip 0건, 종료 코드 0. 컨테이너, 전용 DB와 Docker 네트워크를 회수했다. 운영 성능 SLO 판정은 남아 있다.

## 배포 환경 파일의 이전 버전

2026-11-30 운영 호스트에서 배포 환경 파일과 데이터 백업 설정이 각각 권한 0600인 일반 파일임을 확인했다. 파일 내용과 시크릿 값은 읽지 않았다. 일반 파일의 존재와 권한만으로 이전 배포에 사용한 버전을 확인할 수 없다.

[데이터 백업 런북](../operations/backup.md)은 기존 S3 버킷의 버전 관리를 설명한다. 현재 백업 범위는 DB와 아티팩트이며, 배포 환경 파일의 이전 버전과 배포 체크포인트가 연결됐다는 근거는 없다. 이 저장소를 환경 파일에 쓰려면 접근 주체와 권한 범위, 암호화, 읽을 수 있는 버전 참조, 보존 기간을 승인해야 한다. 환경 파일을 업로드하거나 운영 롤백을 실행하지 않았다. [#587](https://github.com/object-so/swiftregistry-io/issues/587)
