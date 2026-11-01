<!-- 사람의 작업은 PR을 쓰지 않는다(AGENTS.md 5절). 이 템플릿은 Dependabot과 예외 상황에만 쓴다. -->
<!--
PR 제목은 반드시 Conventional Commit 형식이어야 합니다.

  <type>(<scope>): <설명>

  - type: feat | fix | chore | docs | refactor | test | ci | build | perf
  - scope: registry | core | api | worker | cli | web | mcp | skills | infra | ci | docs | deps | release
  - 예: feat(api): publish 엔드포인트에 아카이브 서명 검증 추가

머지는 머지 커밋으로만 진행합니다(squash/rebase 금지).
-->

## 요약 / 배경 (왜)

<!-- 이 변경이 필요한 이유와 해결하려는 문제를 1~3문장으로 설명합니다. -->

## 연결 이슈

<!-- 머지 시 자동으로 닫히도록 Closes 키워드를 사용합니다. -->

- Closes #
- 관련: #

## 변경 사항

<!-- 무엇을 어떻게 바꿨는지 핵심 단위로 나열합니다. 패키지 경계(RegistryCore/API/Worker/CLI/web/mcp)를 명시하면 좋습니다. -->

-
-

## 완료 기준 체크리스트

- [ ] PR 제목이 Conventional Commit 형식을 따릅니다.
- [ ] 연결 이슈의 완료 기준을 모두 충족했습니다.
- [ ] 패키지 경계를 준수했습니다(예: web은 UI만, 도메인 로직은 RegistryCore).
- [ ] 신규/변경 동작에 대한 테스트를 추가하거나 갱신했습니다.
- [ ] 문서(docs/, README, OpenAPI/contracts)를 함께 갱신했습니다(필요 시).
- [ ] i18n 영향이 있다면 ko/en/ja 리소스를 갱신했습니다.
- [ ] CI의 필수 체크 `ci-success`가 통과했습니다.
- [ ] Codex 코드리뷰 코멘트를 확인하고 반영했습니다.

## 테스트 증거

<!-- 실행한 테스트 명령, 결과 요약, 스크린샷/로그를 첨부합니다. -->

```
# 예: swift test, npm test, make ci 출력 등
```

## 보안 영향 체크

- [ ] 인증/인가, 토큰, 서명, 비밀(secret) 처리에 영향을 주지 않습니다(또는 영향과 대응을 아래에 기술).
- [ ] 신뢰할 수 없는 입력(업로드 아카이브, URL, 메타데이터)에 대한 검증을 유지/강화했습니다.
- [ ] 의존성을 추가/변경한 경우 라이선스와 공급망 위험을 검토했습니다.
- [ ] 로그/응답에 민감 정보가 노출되지 않습니다.
- [ ] 심각한 보안 영향이 있는 경우 SECURITY 정책에 따라 별도 보고했습니다.

> 보안 취약점은 공개 이슈/PR로 다루지 말고 SECURITY 정책의 절차를 따르세요.

## 리뷰어 메모

<!-- 리뷰어가 먼저 봐야 할 파일, 의도적으로 남긴 트레이드오프, 후속 작업(follow-up) 등을 적습니다. -->

-
