# 공개 정본과 사용자 콘솔의 인증 경계

상태: accepted · 2026-11-09 · [#581](https://github.com/object-so/swiftregistry-io/issues/581)

공개 사이트의 정본은 `swiftregistry.io`다. `www.swiftregistry.io`는 공개 사이트의 별칭으로 분류하면서 현행 301을 유지한다. `swiftregistry.net`과 `www.swiftregistry.net`도 정본으로 이동한다. www 직접 제공은 별도 렌더·캐시·색인 표면을 늘리므로 선택하지 않았다.

사용자 콘솔은 `console.swiftregistry.io`, 서비스 운영자 콘솔은 `admin.swiftregistry.io`로 분리한다. 사용자 패스키의 새 RP ID는 `console.swiftregistry.io`다. 사용자는 재로그인 후 새 패스키를 등록하며, 전환 검증 중 기존 `app.swiftregistry.io`의 제한된 복구·이관 경로와 기존 키를 보존한다. 기존 app RP ID와 Related Origin Requests를 계속 운영하는 대안은 선택하지 않았다.

세션은 host-only로 유지한다. 재등록·복구가 검증되지 않은 계정을 주소 변경만으로 전환하지 않으며, 부모 도메인 공유 쿠키나 조직 역할을 이용해 운영자 권한을 부여하지 않는다. registry·artifact의 주소와 서명 계약은 보존한다.

두 선택은 질문 `call_8f2c6ab275f64fedb0ea42dcc0fe798b`의 직접 채팅 답변에 따른다. 에이전트가 채팅 결정을 대신 기록함(미인증). 이 기록은 별도로 인증된 GitHub 승인이나 배포 승인을 뜻하지 않는다.

실제 라우팅·인가·복구 계약과 검증 경계는 [호스트 계약](../p2-host-org/host-contract.md)에 있다. 이 ADR의 수용은 DNS·인증 이관의 실행 완료가 아니다.
