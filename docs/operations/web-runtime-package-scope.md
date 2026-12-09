# 웹 런타임 패키지 범위

## 배경과 판단

#572의 develop `94faa87394ef42907281d559dd5f6467b5a0c6c1`은 웹 검사와 이미지 실행을 통과했지만
[CI 42185068257](https://github.com/object-so/swiftregistry-io/actions/runs/42185068257)의 이미지 스캔에서
Debian `zlib1g` 1:1.3.dfsg+really1.3.1-1+b1의 CVE-2026-85091(HIGH)로 차단됐다.
이것은 스캐너 탐지와 정책 차단의 증거이며 웹 서비스의 실제 악용 가능성을 확정한 결과가 아니다.

[Debian 트래커](https://security-tracker.debian.org/tracker/CVE-2026-85091)는 trixie를 취약으로 표시한다.
[upstream 수정](https://github.com/madler/zlib/commit/df84af25dc1942490e1d1c899a07619152a46148)과
[영향 범위 논의](https://github.com/madler/zlib/issues/1310)는 별도로 검토했다. 일부 이견만으로 오탐으로
확정하거나 예외를 추가하지 않는다. 이번 변경은 사용하지 않는 OS 라이브러리를 런타임에서 제외한다.

## 구성

Node 24 빌드 이미지와 바이너리는 유지한다. 런타임은 공식 distroless Debian 13 nonroot 이미지를 조합한다.
두 이미지는 조회한 amd64 manifest에서 기본 14개 레이어가 동일했다.

| 입력 | 최상위 멀티아키텍처 index digest | 최종 이미지에 포함하는 범위 |
|---|---|---|
| base-nossl-debian13:nonroot | e6b0f82595aa1edde72c8054de7a9dca30f0f8f54820c37a167c0ddfc21c5c67 | libc·CA·시간대 등 기본 OS |
| cc-debian13:nonroot | 08476c244888bfb425bae1ae4dd7c17f093e972aab8426883d97f3c6f280f7c1 | gcc-14-base, libgcc-s1, libgomp1, libstdc++6 |

선택한 C++ 패키지는 라이브러리·문서/라이선스·보조 파일·dpkg status와 md5sums를 원래 경로로 복사한다.
취약점이 있는 파일을 남겨 두고 패키지 정보를 지우는 방식은 사용하지 않는다. libssl3t64·libzstd1·zlib1g는
최종 OS 패키지 집합에 포함하지 않는다. 새 배포판이나 Alpine으로 바꾸지 않으며 쉘·패키지 관리자를 추가하지 않는다.

CVE-2026-136270 수정판이 distroless 베이스에 반영될 때까지 빌드 단계에서 Debian 보안 패키지의
`libc6` 파일과 패키지 목록을 함께 복사한다. 최소 허용 버전은 `2.41-12+deb13u6`이다.
amd64와 arm64의 고정 베이스가 수정 버전을 포함하면 이 빌드 단계와 복사 지시를 제거한다.
[Debian 보안 공지](https://security-tracker.debian.org/tracker/DSA-6693-1)

`COPY --parents`는 [Dockerfile 1.20](https://docs.docker.com/reference/dockerfile/)부터 정식 지원한다.
기존 frontend digest의 실제 버전은 1.27.1이며 이를 유지한다. 경로를 평탄화하지 않아 라이브러리와 패키지 정보가
서로 다른 위치를 가리키지 않도록 한다.

## 검증과 남은 경계

이미지 빌드 안에서 네트워크 없이 TLS context·Node gzip 왕복·패키지 정보를 확인한다.
기존 nonroot Node 24·Sharp의 실제 PNG 생성 검사를 유지한다. 별도 CI 런타임은 read-only·network none과
운영 데이터 없는 HTTP/프록시 fixture를 유지한다. HIGH/CRITICAL과 OS·Node 패키지 coverage 게이트는 변경하지 않는다.

Linux 자체 러너에서 빌드·런타임·전체 스캔의 실제 결과를 확인하기 전 수정 완료로 표시하지 않는다.
로컬 소스/OCI manifest 대조는 실행 검증을 대체하지 않으며 ARM64 이미지의 실행 성공도 별도로 확인해야 한다.
원본 이미지 서명 검증 완료를 이 문서로 주장하지 않는다. 사용한 공개 registry의 내용은 digest로 검증했다.

구성 검증 기록은 #572와 CI 42192057947 attempt2에 있다. 해당 Linux 실행은 Node 24.22.1·UID 65532에서
TLS·압축·브랜드 PNG 변환, 읽기 전용 HTTP fixture, Node 21개·OS 11개 패키지의 HIGH/CRITICAL 0을 확인했다.
공통 로고는 별도 사용자 결정에 따라 최적화한 정적 PNG 사본을 직접 제공한다. 이미지 요청 때문에 런타임에
쓰기 가능한 디스크 캐시를 추가하지 않는다. 원본·배포 사본과 보조 읽기 전용 검증은
`docs/web-design-foundation.md` 및 #572의 최종 근거를 따른다.

v0.19.2 후보의 웹 최종 이미지에는 Debian `zlib1g`가 없으므로 CVE-2026-76844 예외를 제거했다.
고정 AMD64 이미지에서 Node.js 24.22.3, UID 65532, 읽기 전용 상태와 HTTP 6건을 확인했고,
예외 없는 스캔에서 Node 패키지 21개와 Debian 패키지 11개에 HIGH/CRITICAL이 없었다.
이 검증은 해당 후보 이미지에 해당한다. 운영 반영은 배포 기록으로 판단한다. [실행 기록](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7393266479)

되돌림은 이 패키징 변경만 대상으로 한다. 이전 이미지에는 이번 스캔 차단이 남으므로 검증 없이 운영에 올리지 않는다.
source·런타임·스캔 자원은 실행 소유 식별자로만 관리하며 공용 캐시나 운영 볼륨은 지우지 않는다.
