# 이미지 하드닝과 non-root 전환: intent

- 작성: 2026-10-31
- 관련: #123, #118
- 이력: [org-transfer-and-backlog](../../intent/org-transfer-and-backlog/intent.md)

## 왜

#123의 non-root, digest pin, 이미지 스캔 기준이 체크되지 않았다. 운영 MinIO는 재조회에서 UID 0이었다. 합성 볼륨 전환과 rollback은 검증했지만 운영 데이터 전환은 하지 않았다.

## 성공 조건

- #123 수용 기준의 증거 확보
- 운영 볼륨의 일관된 스냅샷, 소유권 전환, rollback 절차 실증
- Caddy non-root 검증

## 범위 밖

- S3 비용이 드는 새 저장소
- 데이터베이스 스키마 변경

수치와 상태는 2026-10-31 조회값이다. 착수 시 다시 조회한다.
