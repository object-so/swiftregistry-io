# 결제·사용량·스케줄러: intent

- 작성: 2026-11-03
- 관련: #104, #105, #106, #107, #108, #109, #110, #283, #451, #551, #552
- 상위 플랜: [s8 대조](../s8-reconciliation/plan.md)

## 왜

결제, 플랜, entitlement, 사용량, 다운로드 기록이 모두 없다. `/billing`은 mock이다. worker `run()`은 sleep만 한다.

## 사용자 결정

| 항목 | 결정 | 상태 |
|---|---|---|
| 요금 | Free(public 전용, 저장 1GB, 전송 10GB, 초과 차단), Pro(월 ₩9,900, private 10, 저장 10GB, 전송 100GB, 초과 GB당 ₩100), Enterprise(계약값, SSO) | 결정 완료(Free 한도와 10분 버킷은 에이전트 추천값을 사용자가 플랜 승인으로 수용) |
| 전송 측정 | 서명 URL 발급 시 byte_size, 멱등 키 `(조직, 아티팩트, 요청자, 10분 버킷)` | 결정 완료 |
| 단위 | GB=10^9 바이트, UTC 달력 월, 초과 GB 올림, 저장 초과는 신규 게시 차단 | 결정 완료 |
| Toss | 테스트 키 `~/.config/swiftregistry/secrets/toss-test-{sk,security}` | 구현 가능 |
| 운영 결제 | 빌링 계약 확인과 s3 공개 뒤 | 사용자 대기 |
| 스케줄러 | worker run 루프 내장, Postgres advisory lock | 결정 완료 |
| 영업 문의 | contact@object.so | 결정 완료 |

상태 값: 결정 완료, 구현 가능, 외부 대기(자동 재개), 사용자 대기(승인 주체, 증거, 중단 지점을 함께 적는다).

## 성공 조건

- plan, subscription, usage 스키마와 entitlement 게이팅
- 다운로드 전송 기록과 usage 집계 job
- Toss 빌링키, 정기 결제, 웹훅(테스트 키)
- billing 대시보드와 checkout 실데이터

## 범위 밖

- 라이브 키 결제
- 세금계산서 자동 발행
