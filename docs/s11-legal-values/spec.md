# 법무 문서 확정값 반영: spec

수용 기준의 정본은 #454 본문이다. 작업 방식과 승급 조건은 [AGENTS.md](../../AGENTS.md)를 따른다.

## 바꿀 곳

| 파일 | 위치 | 넣을 값 |
|---|---|---|
| `terms.ko.md`, `privacy.ko.md`, `refund.ko.md` | 3행 시행일 | 2026-12-01 |
| `privacy.ko.md` | 23행 접속 기록 | 3개월 |
| `privacy.ko.md` | 34행 국외 이전 | 없음(실측 결과와 일치할 때) |
| `terms.ko.md` | 43행 공개 패키지 | 공개 릴리스는 의존 빌드 보호를 위해 보존하고 작성자 연결만 해제 |
| `refund.ko.md` | 11행 중도 해지 | 환불 없음, 결제한 기간 끝까지 이용 |
| `refund.ko.md` | 추가 | 결제 실패 3일 유예와 재시도, 기간 내 재구독 무청구, 중복·오청구는 환불 검토 |

## 필수 시나리오

- 수탁사 실측: compose, 배포 설정, 환경 템플릿에서 메일 발송(SES 리전), 결제(토스), 호스팅·저장소 리전을 읽어 원장 표로 적는다. 비밀값은 키 이름만 본다.
- 실측이 "국외 이전 없음"과 다르면 문구를 바꾸지 않고 원장에 공개 차단 항목으로 적는다.
- `web/lib/legal.ts`의 한국어 단일 로딩과 `LEGAL_PUBLISHED` 기본값은 바꾸지 않는다.

## 검증 명령

- `grep -rn "확인 필요" web/content/legal` 결과 0건
- `pnpm --dir web run lint`, `pnpm --dir web run build`, 법무 관련 web unit
