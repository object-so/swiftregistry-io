# Security Policy

Swift Registry는 소프트웨어 공급망(supply-chain) 제품이므로, 높은 보안 기준을 스스로에게 적용합니다.

## Reporting a vulnerability

**보안 신고는 공개 이슈로 등록하지 마십시오.** **security@object.so** 로 이메일을 보내시거나, 이 저장소의 GitHub *Report a vulnerability* / 비공개 보안 advisory 기능을 이용해 주십시오. 영향을 받는 컴포넌트, 버전/커밋, 재현 절차, 영향 범위를 함께 적어 주십시오. 영업일 기준 3일 이내에 접수 확인을 드리고, 조치가 완료될 때까지 진행 상황을 계속 공유하는 것을 목표로 합니다. 공개 공시 전에 수정에 필요한 합리적인 시간을 허용해 주시기 바랍니다.

## Supported versions

1.0 이전 단계적 빌드 기간에는 최신 `main`과 가장 최근의 `0.x` 릴리스에만 수정 사항이 적용됩니다.

## Security posture (engineering invariants)

다음 항목들은 코드로 강제되며, 모든 PR에서 검토됩니다.

- **Secrets**: 절대 로깅하지 않습니다. API 토큰은 저장 시 해시 처리(pepper 적용)하며, 생성 시 한 번만 노출됩니다. 운영 환경에서는 TLS가 필수이고, 쿠키 세션에는 secure 쿠키 + CSRF 보호를 적용하며, CORS는 제한합니다.
- **Artifacts**: 릴리스가 publish되면 불변(immutable)이 됩니다. 비공개 아티팩트는 단기 유효 서명 URL(short-lived signed URL)로 제공하며(운영 환경에서는 API를 통해 스트리밍하지 않습니다), 버킷은 공개 쓰기가 차단됩니다.
- **Archive handling**: 모든 업로드에 대해 Zip Slip, zip-bomb, 최대 파일 개수, 최대 비압축 크기(max uncompressed-size)를 검사합니다. 경로 파라미터를 검증하며, 경로 탈출(path traversal)을 허용하지 않습니다.
- **Outbound fetchers** (import / JFrog / GitHub URL): SSRF 보호를 적용합니다. Enterprise Server에서는 엔터프라이즈 프록시 및 no-outbound 모드를 지원합니다.
- **Signing vs auth**: API 토큰 인가와 X.509 서명 인증서(signing-certificate) 인가는 별개입니다. 인증서 체인을 검증하고, 지문(fingerprint)을 저장하며, 폐기/차단된 서명자는 거부하고, 만료 임박 인증서는 노출하여 알리며, 모든 서명자 사용을 감사(audit)합니다.
- **Auditing**: 보안 민감 작업은 불변 감사 이벤트(immutable audit event)를 발생시킵니다. 토큰은 폐기 가능하며, registry/publish 엔드포인트에는 rate-limiting 훅이 적용됩니다.

각 통제가 어디에 구현되어 있는지는 `AGENTS.md`와 단계별 이슈를 참고하십시오.
