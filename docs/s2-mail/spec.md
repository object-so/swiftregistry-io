# 운영 메일(SES·SMTP): spec

수용 기준의 정본은 이슈 본문(#235, #545)이다. 여기에는 실행 결정과 필수 시나리오를 적는다.

## 공통 규칙

작업 방식, 승급 조건, 러너 제한, 자원 회수는 [AGENTS.md](../../AGENTS.md)를 따른다. 결정의 정본은 이 디렉터리의 intent.md "사용자 결정" 표와 연결 이슈 본문이다. 결정 출처는 2026-11-03 AskUserQuestion이며 에이전트가 채팅 결정을 대신 기록함(미인증).

## 필수 시나리오

- SES 응답 오류와 타임아웃에서 토큰 무효화(`AccountActionDelivery` 기존 동작 유지)
- `disabled`일 때 복구 기능이 비활성 안내를 반환하고 관리자 복구 절차가 문서화됨
- SES 차단 환경에서 smtp로 복구, 인증, 초대 메일 발송
- 비밀값이 로그에 남지 않음

## 검증 명령

feature 단계는 빌드와 컴파일까지 확인한다. 전체 테스트는 승급 전 최종 SHA에서 [AGENTS.md](../../AGENTS.md) 4절 세트로 실행한다.

- 서버 컴파일: `swift build --package-path server --build-tests`
- 웹 컴파일: `pnpm --dir web run lint`, `pnpm --dir web run build`
- 발견, 실행, 실패, skip 수와 종료 코드를 기록한다. 아래 필수 시나리오의 테스트가 없거나 skip이면 미검증이다.
- 새 가드는 운영 코드를 일부러 틀려 실패하는지 확인하고 실패한 테스트 이름을 남긴다.
