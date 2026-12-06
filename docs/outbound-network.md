# 아웃바운드 프록시

JFrog 연결 점검의 서버·CLI 공통 transport는 런타임 HTTPS_PROXY를 읽는다. 값이 없거나 빈 값이면 기존 직접 연결을 사용한다. 설정하면 HTTP CONNECT 프록시를 사용하며, 잘못된 값은 직접 연결로 되돌리지 않고 연결을 거부한다.

```bash
HTTPS_PROXY=http://proxy.example:3128 swiftregistry jfrog test-auth --url https://packages.example.com/swift
```

프록시 URL은 최대2048바이트의 http 스킴, hostname, 선택적 1–65535 포트를 받는다. 포트가 없으면80이다. 경로는 없거나 /만 가능하고 query·fragment·제어문자·공백은 거부한다. 지원하지 않는 https 프록시·SOCKS URL도 거부한다. userinfo가 있으면 라이브러리의 Proxy-Authorization을 사용하며 값은 진단 출력에 남기지 않는다. 운영 자격 증명은 승인된 비밀 관리 경로로 주입한다. 이 문서의 예시는 자격 증명을 포함하지 않는다.

프록시 gateway는 운영자가 설정하는 신뢰 경계라 내부 주소를 사용할 수 있다. 패키지 저장소 주소는 기존 URL/DNS 검증을 계속 거친다. 사설·예약 주소가 하나라도 나오면 요청을 차단하고, 통과한 숫자IP를 DNS override로 고정한다. CONNECT도 그 숫자IP로 향하며 원래 호스트의 TLS/SNI·Host 처리는 라이브러리에 맡긴다. redirect 차단과 기존 connect/read/deadline 설정을 유지한다. TLS 검증을 끄지 않는다.

## 배포 설정과 검증

Enterprise Compose의 API, worker, migrate와 Helm의 API, worker에 `REGISTRY_NO_OUTBOUND`를 전달한다. 이 값이 켜져 있으면 JFrog 서버·CLI 점검은 DNS 확인, 프록시 연결, 자격 증명 조회 전에 중단한다. 프록시 값이 잘못되면 직접 연결을 시도하지 않는다. [Enterprise Compose 설치](../infra/enterprise/install/README.md)

[Linux 서버·CLI CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241070)에서 `testConnectTunnelPinsAddressAndValidatesTLS`가 실제 루프백 CONNECT 터널과 합성 TLS 서버를 사용해 통과했다. 터널의 목적지는 검증된 숫자 IP였고, TLS SNI에는 요청한 호스트명이 유지됐다. 올바른 인증서에서 HEAD 204를 받았으며 호스트명이 다르면 인증서를 거부했다. HTTP 302의 후속 요청은 없었다. 별도 API·CLI 시험에서 no-outbound 상태의 조기 중단을 확인했고, [운영 스크립트 CI](https://github.com/object-so/swiftregistry-io/actions/runs/47613223090/job/145990241062)는 Compose와 Helm의 환경 변수 전달을 확인했다.

실제 Enterprise 게이트웨이의 수용 검증은 [#118](https://github.com/object-so/swiftregistry-io/issues/118)에서 추적한다. 승인된 게이트웨이와 대상에서 TLS 성공·거부 및 no-outbound의 DNS·CONNECT 부재를 각각 확인한다. 설치 프로파일의 최초 기동과 헬스체크는 [#125](https://github.com/object-so/swiftregistry-io/issues/125)에서 추적한다.

설정 범위는 JFrog 연결 점검이다. 일반 시스템 `HTTP_PROXY`·`NO_PROXY`, 프록시까지의 TLS 및 다른 fetcher는 별도 지원 범위다.

AsyncHTTPClient 버전 근거는 잠금 파일에 대응하는 [1.34.0 Proxy 소스](https://github.com/swift-server/async-http-client/blob/1.34.0/Sources/AsyncHTTPClient/HTTPClient%2BProxy.swift)다. 2026-10-14에 확인했다.
