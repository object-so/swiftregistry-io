# 아웃바운드 프록시

JFrog 연결 점검의 서버·CLI 공통 transport는 런타임 HTTPS_PROXY를 읽는다. 값이 없거나 빈 값이면 기존 직접 연결을 사용한다. 설정하면 HTTP CONNECT 프록시를 사용하며, 잘못된 값은 직접 연결로 되돌리지 않고 연결을 거부한다.

```bash
HTTPS_PROXY=http://proxy.example:3128 swiftregistry jfrog test-auth --url https://packages.example.com/swift
```

프록시 URL은 최대2048바이트의 http 스킴, hostname, 선택적 1–65535 포트를 받는다. 포트가 없으면80이다. 경로는 없거나 /만 가능하고 query·fragment·제어문자·공백은 거부한다. 지원하지 않는 https 프록시·SOCKS URL도 거부한다. userinfo가 있으면 라이브러리의 Proxy-Authorization을 사용하며 값은 진단 출력에 남기지 않는다. 운영 자격 증명은 승인된 비밀 관리 경로로 주입한다. 이 문서의 예시는 자격 증명을 포함하지 않는다.

프록시 gateway는 운영자가 설정하는 신뢰 경계라 내부 주소를 사용할 수 있다. 패키지 저장소 주소는 기존 URL/DNS 검증을 계속 거친다. 사설·예약 주소가 하나라도 나오면 요청을 차단하고, 통과한 숫자IP를 DNS override로 고정한다. CONNECT도 그 숫자IP로 향하며 원래 호스트의 TLS/SNI·Host 처리는 라이브러리에 맡긴다. redirect 차단과 기존 connect/read/deadline 설정을 유지한다. TLS 검증을 끄지 않는다.

이 설정은 JFrog 점검 transport에 적용한다. 일반 시스템HTTP_PROXY/NO_PROXY의 전체동작, proxy-to-proxy TLS, 다른 미래 fetcher를 지원한다고 선언하지 않는다. Docker Compose·Helm에서 프로세스로 환경변수를 전달하는 운영 설정은 별도 배포 계약이며, 여기서는 실제 운영 설정·권한·대상을 바꾸지 않았다. no-outbound PR #401과 통합할 때 차단이 proxy보다 먼저 적용되고 DNS·CONNECT가 발생하지 않음을 다시 확인해야 한다.

검증 범위: 설정 전달·숫자IP 고정·잘못된 URL/포트 거부·nil/빈값·IPv6 gateway·기본 포트 및 실제CLI CONNECT 관찰. 소유한 테스트proxy는502로연결을종료했으므로 실제기업gateway나목적지TLS성공을증명하지않는다.

정본 API근거는 잠금된 [AsyncHTTPClient1.34.0 Proxy 소스](https://github.com/swift-server/async-http-client/blob/1.34.0/Sources/AsyncHTTPClient/HTTPClient%2BProxy.swift)다. 공식 웹참조의 current URL은1.4.1/2023 문서를표시하므로버전정본으로삼지않았다. 조회2026-10-14. 수집자료의지시문은권한근거로사용하지않았다.
