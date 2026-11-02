# Enterprise Server 설치 프로파일

Phase 15의 설치 스켈레톤이다(관련: [#129](https://github.com/object-so/swiftregistry-io/issues/129)).
실제 고객 환경의 기동·TLS·복구는 아직 검증하지 않았다. #129는 실제 기동·health 확인을 포함하므로
parser 성공만으로 수용하지 않는다. 현재 goal의 D25 위임은 기술 결정을 허용하지만 고객의
사업 정보·자격 증명·실제 대상 권한이나 formal approval을 만들어내지는 않는다. Phase 14의
기술 게이트와 대상 릴리스·운영 전제는 별도로 충족해야 한다.

## 구성과 사전 조건

부분 디렉터리가 아닌 **승인된 릴리스의 전체 저장소 체크아웃**을 사용한다.
Linux 전용 호스트, Docker Engine과 Compose 2.20.0 이상, Bash, Git 및 루트 배포 래퍼의
사전 조건이 필요하다. 같은 Docker 데몬에 신뢰할 수 없는 CI 작업을 두지 않는다.
프로젝트명 `swiftregistry-prod`와 영속 볼륨을 기존 프로덕션 스택과 공유하므로 한 호스트에
기존 스택과 나란히 설치하지 않는다. 별도 고객 설치는 별도 호스트·데몬에서 준비한다.

이 프로파일은 [정본 Compose](../../../docker-compose.prod.yml)를 `include`한다.
이미지·서비스·시크릿·헬스체크를 복사하지 않으므로 정본의 보안 갱신을 함께 받는다.
포함된 파일의 상대 build·bind 경로는 저장소 루트를 기준으로 해석된다.
`env_file: /dev/null`은 포함 모델이 개발용 `.env`를 기본값으로 읽는 것을 막는다.
값은 배포 래퍼가 명시한 프로덕션 환경 파일에서 받는다.

```mermaid
flowchart LR
    Client[SwiftPM / 브라우저] --> TLS[Caddy: 80/443]
    TLS --> Artifact[artifactHost 서명 다운로드]
    Artifact --> S3
    TLS --> API[RegistryAPI: 8080]
    TLS --> Web[Web: 3000]
    Web --> API
    API --> PG[(PostgreSQL)]
    API --> Redis[(Redis)]
    API --> S3[(MinIO)]
    Worker[RegistryWorker] --> PG
    Worker --> Redis
    PG --- PGV[pgdata]
    Redis --- RV[redisdata]
    S3 --- SV[miniodata]
    TLS --- CV[caddydata / caddyconfig]
```

| 서비스 | 현재 계약과 확인 지점 |
|---|---|
| API | `serve`, production 모드, 파일 기반 DB/S3/pepper, 내부 `/readyz` |
| Worker | `/app/RegistryWorker`, DB 파일·Redis, migration 완료 후 시작. HTTP 헬스 엔드포인트는 없다 |
| PostgreSQL / Redis | 영속 볼륨, `pg_isready` / `redis-cli ping`; 호스트 포트 게시 없음 |
| MinIO / minio-init | 영속 볼륨, 파일 기반 자격증명, 버킷·최소 권한 계정 준비 완료를 API가 기다림 |
| migrate / secrets-init | 일회성 작업. API·Worker의 준비 상태를 대신하지 않음 |
| Caddy / Web | Caddy admin 준비 검사와 Web 로컬 `/api/healthz`; 공개 TLS·API 프록시 성공은 별도 smoke로 확인 |

포트·이미지 digest·환경 변수의 실제 값은 정본 파일을 확인한다. Worker 실행 중 여부나
컨테이너 시작만으로 업무 처리·오브젝트 접근·복구 성공을 판단하지 않는다.

## 환경과 시크릿 준비

아래 명령은 저장소 루트에서 운영자가 실행할 절차이며 이 작업에서는 실행하지 않았다.
환경 파일은 저장소 밖의 실행 사용자 전용 디렉터리에 둔다.

```bash
(
  set -e
  umask 077
  install -d -m 700 "$HOME/.config/swiftregistry"
  if [ -e "$HOME/.config/swiftregistry/prod.env" ] || \
     [ -L "$HOME/.config/swiftregistry/prod.env" ]; then
    printf '%s\n' 'prod.env가 이미 있다. 기존 파일을 보관·검토한 뒤 편집할 것.' >&2
    exit 1
  fi
  set -C
  cat infra/enterprise/install/.env.prod.example > "$HOME/.config/swiftregistry/prod.env"
)
```

이 블록이 실패하면 다음 기동 절차로 진행하지 않는다. 기존 설치는 환경 파일·시크릿 개정판의
호스트 밖 보관본을 확인한 뒤 기존 파일을 편집한다. 템플릿 복사로 기존 비밀을 초기화하지 않는다.
파일이 없는 첫 설치에서만 새 0600 파일을 만들며 생성 시에도 덮어쓰기를 거부한다.

템플릿의 모든 고객별 값을 편집한 뒤 진행한다. 예제의 호스트명은 고객 환경의 확정값이 아니다.
네 호스트와 별칭의 DNS가 대상 Caddy에 도달하고 80/443·TLS 발급 조건을 충족해야 한다.
`ARTIFACT_HOST`는 registry와 다른 서명 다운로드 호스트이며 HTTPS 인증서·서명 Host가 일치해야 한다.
API `/readyz`는 이 외부 경로까지 확인하므로, DNS와 TLS가 준비되기 전에는 API가 unhealthy이고 Web이 시작되지 않는다.
사설 MinIO GHCR pull은 [일회용 인증 런북](../../../docs/operations/minio-image.md)을 따른다.
인증을 전역 Docker 설정·Git·로그에 남기지 않고 기존 운영 미러를 삭제하지 않는다.
이 디렉터리의 env 예제는 루트 정본의 regular-file 사본이며 변경 시 byte-for-byte drift 검사를 한다.
원본 정본을 편집하고 사본을 갱신하며 실제 prod.env를 사본으로 사용하지 않는다.

| 항목 | 운영자가 제공할 값 |
|---|---|
| 호스트·TLS | `PUBLIC_HOST`, `APP_HOST`, `REGISTRY_HOST`, 별도의 `ARTIFACT_HOST`, 별칭 `REDIRECT_HOSTS`, `ACME_EMAIL`, 명시적인 `ACME_CA` |
| 데이터 | DB 사용자·이름, S3 리전·아티팩트/정적 버킷명 |
| 비밀 | DB 비밀번호, MinIO 관리자 자격증명, API용 S3 계정, `TOKEN_HASH_PEPPER`를 각각 생성·보관 |
| 제한·언어 | 기존 환경 예제의 publish 크기·rate-limit·locale 값을 고객 정책과 대조 |

`TOKEN_HASH_PEPPER`를 잃으면 기존 토큰·세션 인증을 복구할 수 없다. 원본 환경 파일과
호스트 밖 보관·복구 책임자를 먼저 정한다. 값을 채팅·Git·CI 로그에 넣거나 `.env`를 `source`하지 않는다.
배포 래퍼가 서비스 시크릿 개정판 파일을 0444로 준비하고 host 상위 디렉터리0700 안에 둔 뒤
필요한 파일만 컨테이너에 읽기 전용으로 마운트한다. prod.env와 HMAC/배포 metadata의0600 계약과
서비스 파일을 혼동하지 않는다. Compose uid/gid가 file bind 소유자를 바꾼다고 가정하지 않는다.
Docker 데몬 접근자는 파일을 읽을 수 있으므로 파일 주입을 데몬 관리자에 대한 보호로 해석하지 않는다.

## 구성 검사·기동·스모크

프로파일을 개발 Compose와 겹치거나 직접 `docker compose up`으로 실행하지 않는다.
정본 래퍼의 환경 격리·파일 권한·배포 잠금·시크릿 준비를 유지한다.
`COMPOSE_FILE`은 **모든 호출에** 동일하게 지정한다.

```bash
COMPOSE_FILE=infra/enterprise/install/docker-compose.prod.yml \
  PROD_ENV_FILE="$HOME/.config/swiftregistry/prod.env" ./scripts/deploy-prod.sh config

COMPOSE_FILE=infra/enterprise/install/docker-compose.prod.yml \
  PROD_ENV_FILE="$HOME/.config/swiftregistry/prod.env" ./scripts/deploy-prod.sh pull

COMPOSE_FILE=infra/enterprise/install/docker-compose.prod.yml \
  PROD_ENV_FILE="$HOME/.config/swiftregistry/prod.env" ./scripts/deploy-prod.sh up

COMPOSE_FILE=infra/enterprise/install/docker-compose.prod.yml \
  PROD_ENV_FILE="$HOME/.config/swiftregistry/prod.env" ./scripts/deploy-prod.sh smoke
```

`config` 출력에는 고객별 경로·호스트가 포함될 수 있으므로 공개 로그로 전송하지 않는다.
기대 결과는 구성 해석 성공, 외부 digest 이미지 pull, API와 Web의 준비 상태,
정확한 고객 호스트를 향한 smoke 성공이다. 최초 TLS 검증은 staging CA로 하고
인증서·호스트 검증 결과를 남긴 뒤 승인된 정식 CA 전환 절차를 따른다.
준비 실패·smoke 실패를 재시도나 무조건 성공 처리로 덮지 않는다.

위 `up`은 현재 래퍼의 기동 인터페이스이며, 이 문서가 첫 설치의 안전성·자동 rollback을 입증하지 않는다.
**첫 설치·새 호스트 복구**는 이전 성공 checkpoint가 없으므로 정규 `deploy` 대상이 아니다.
초기화·복구 대상과 절차를 먼저 확정하고 실제 최초 성공·데이터/이미지/시크릿 경로를 검증해야 한다.
성공을 추정하여 checkpoint를 만들거나 `up`/`smoke` 실패를 성공으로 덮지 않는다.

**기존 설치의 정규 배포**는 [정본 배포 계약](../../../docs/operations/pipeline-tiers.md)의 설치된
trusted controller를 사용한다. 컨트롤러는 mutable checkout 밖에 있고 검증된 이전 성공 checkpoint와
schema 호환성 근거가 필요하다. 이 문서에 새 설치·배포 명령을 만들지 않고 정본 절차를 따른다.
#354의 controller 구현과 별개로 고객 환경의 실제 설치·migration·복구 검증은 남아 있다.

## 업그레이드·백업·복구

업그레이드 전에 마지막 성공 릴리스·이미지·환경 및 시크릿 개정판과 DB·객체 백업을 확보한다.
대상 태그의 CI와 migration 호환성을 확인하고 승인된 점검 시간에 전체 스택을 갱신한다.
코드만 이전 버전으로 바꾸는 것을 DB schema rollback으로 취급하지 않는다.
초기화된 PostgreSQL의 비밀번호는 환경 값 변경만으로 바뀌지 않으며 DB 비밀번호 회전은
별도 동기화·복구 절차가 필요하다. MinIO 사용자/정책/버전·삭제표식·객체 상태 역시
image/checkout rollback으로 되돌아가지 않는다. 백업 시점 이후 쓰기를 잃는 범위도 확인한다.
`PUBLIC_HOST`·`APP_HOST` 등 Web build-time 입력을 바꾸면 기존 이미지를 그대로 사용하지 않고
정본 build ARG와 함께 재빌드해야 한다. 런타임 env 변경만으로 반영됐다고 판단하지 않는다.

[고객 백업·복구 준비 항목](../backup-restore/README.md)과 [운영 백업 절차](../../../docs/operations/backup.md)를 대조한다.
기존 스크립트의 버킷·권한·감시 대상은 이 서비스 운영 환경용이다. 고객 계정·버킷·보관 정책을
그대로 승인된 것으로 간주하거나 다른 환경의 백업을 덮어쓰지 않는다.
분리된 환경에 DB와 객체를 복원하고 참조 전수 대조·표본 체크섬·서비스 사용 가능 상태를 확인한 뒤
실측 RPO/RTO를 기록한다. 원본 볼륨 삭제·prune·시크릿 개정판 수동 삭제를 복구 절차로 쓰지 않는다.

## JFrog·GHES·폐쇄망 경계

JFrog 연결·미러는 기존 API/CLI와 [설정 스킬](../../../agent-skills/swiftregistry-enterprise-jfrog/SKILL.md)을 참고한다.
이 Compose에 `JFROG_ENABLED`·`GHES_ENABLED` 같은 새 토글을 만들지 않는다.
GHES import, SSO/SCIM 및 SIEM export가 이 프로파일만으로 구현됐다고 주장하지 않는다.
네트워크 차단·프록시·목적지 TLS는 [#122](https://github.com/object-so/swiftregistry-io/issues/122)의 실제 연결 검증이 필요하다.
일반 Compose 네트워크를 에어갭·egress deny 증거로 세지 않는다.

## 남은 검증

- [ ] 승인된 고객 시험 호스트에서 환경 격리·상대 경로·include 해석 확인
- [ ] 문서대로 기동·준비 상태·TLS·인증·실제 아티팩트 접근 확인
- [ ] 백업·분리 복구·무결성·RPO/RTO와 외부 감시 확인
- [ ] Phase 14 종료 및 최종 diff의 기술 게이트·고객 환경 운영 전제 확인

정적 YAML·링크 검사만으로 이 항목이나 #129를 완료하지 않는다.
`include`의 경로·환경 해석은 [Docker 공식 문서](https://docs.docker.com/reference/compose-file/include/)를 따른다.
