# 온프레미스 운영 런북

프로덕션은 온프레미스 호스트 한 대의 Docker Compose 스택입니다. 이 문서는 운영에서 하는 일을 한곳에 모으고,
자세한 규칙은 각 문서로 안내합니다. 명령의 세부는 각 스크립트의 머리말에 있습니다.
시크릿 값, 호스트 주소, 내부 경로는 이 문서와 이슈·PR에 적지 않습니다.

| 하려는 일 | 어디를 보나 |
|---|---|
| 배포, 되돌리기 | [`pipeline-tiers.md`](./pipeline-tiers.md) |
| 주기 점검·의존성 갱신·릴리스 순서·기한 항목 | [`maintenance.md`](./maintenance.md) |
| 백업 구성·예약·감시 | [`backup.md`](./backup.md) |
| 복구 실증·재해 복구·전환 전 검사 | [`disaster-recovery.md`](./disaster-recovery.md) |
| 인증서 확인 | 이 문서의 «인증서» |
| 공인 주소가 바뀌었을 때 | 이 문서의 «공인 주소와 DNS» |

가입이 닫힌 운영에서 심사 계정 생성: `swiftregistry admin create-owner --email reviewer@example.com --org-name "Toss Review" --org-slug toss-review --environment production`
같은 계정·조직으로 재실행하면 변경하지 않으며, 기존 멤버십이 owner가 아니면 실패합니다.
비밀번호는 이후 기존 `swiftregistry admin reset-password --email reviewer@example.com --environment production`으로 설정합니다.

## 배포

검증된 이전 성공 배포가 있는 기존 설치의 정규 배포는 설치된 controller의 `deploy deploy <tag|origin/main>`으로 수행합니다.
`deploy` 구현과 AGENTS·이 런북·배포 티어 계약·활성 계획/명세가 모두 승인되어 `main`에서 정합되기 전에는 운영 배포를 보류합니다.
최초 설치·새 호스트 복구에는 이 명령을 사용하지 않습니다. 해당 초기화·복구 절차가 별도로 승인·확정되지 않았다면
보류하며, 통과시키기 위해 checkpoint를 임의로 만들지 않습니다. `up`·`smoke`를 따로 호출하거나 `docker compose`를
직접 호출하여 정규 배포를 대신하지 않습니다.

1. 승인된 배포 대상과 접근 권한, 디스크 공간, 백업·복구 지점을 먼저 확인합니다.
2. 마지막 성공 커밋과 시크릿 개정판의 검증된 checkpoint가 필요합니다. 기록이 없으면 중단하며 현재 `HEAD`로
   추정하거나 기록을 임의로 만들지 않습니다.
3. 깨끗한 작업 트리에서 승인된 태그 또는 `origin/main`을 명시합니다. `deploy`는 해당 SHA의 정확한 main push CI
   실행·시도와 `ci-success` 성공을 확인하고, 같은 잠금에서 기동·리로드·스모크·성공 기록 확정을 수행합니다.

스모크는 세 호스트(공개 사이트, 앱, 레지스트리)의 응답, 리다이렉트, 호스트 분리, 인증 경계와 인증서를
확인합니다. 규칙의 전문과 시크릿·스키마 변경의 한계는 [배포 티어 계약](./pipeline-tiers.md)에 있습니다.

## 배포 전 호환성과 컨트롤러 검증

스키마 변경 뒤 이전 바이너리를 다시 실행해도 되는지와, 대상 checkout·복구 뒤에도 배포 컨트롤러를 재호출할 수 있는지를 사전에 검증해야 합니다.
컨트롤러는 `scripts/install-deploy-controller.py`로 검증된 깨끗한 커밋에서 checkout 밖의 새 전용 디렉터리에 설치합니다.
설치기는 커밋의 배포·스모크 스크립트와 source-commit 기록을 보관하고, 저장소 경로를 고정한 `deploy` launcher를 만듭니다.
기존 디렉터리·심볼릭 링크 경유·안전하지 않은 소유권/권한·dirty checkout은 거부하며 스택은 기동하지 않습니다.
대상·복구 checkout에 스크립트가 없어도 설치된 같은 컨트롤러와 스모크를 재호출합니다. 업그레이드는 새 디렉터리에 설치하며
진행 중인 배포가 사용하는 번들을 덮어쓰거나 삭제하지 않습니다. 설치된 번들은 일회용 테스트 자원이 아닌 운영 결과물입니다.

스키마 호환성은 아직 이 컨트롤러가 검증하지 않습니다. 대상 migration이 이전 바이너리와 호환되지 않거나 이를 입증할 수 없으면,
자동 코드 rollback을 전제로 호출하지 않고 기존 승인 범위의 스키마별 복구 절차를 먼저 확정합니다.
스키마 검증·이전 성공 checkpoint·격리 Compose/운영 실증을 충족하기 전에는 정규 배포를 활성화하지 않습니다.

## 되돌리기

기동 전 사전 검사 실패에는 이전 checkout만 복원하고 실행 중인 스택은 재기동하지 않습니다. 기동을 시도한 뒤
실패하면 동일한 잠금에서 기록된 이전 커밋·시크릿으로 복구 기동과 스모크를 수행하며, 복구에 성공해도 원래 배포
명령은 실패로 끝납니다. 잠금 상실·복구 실패에는 중단하고 승인된 수동 복구 절차를 따릅니다.

성공 checkpoint 확정 뒤 잠금 해제만 실패한 경우에는 검증된 배포를 되돌리지 않습니다. 오류 메시지와 실제
checkpoint·잠금 상태를 확인하며, 명령 실패만 보고 별도 `up`을 실행하지 않습니다. **볼륨은 건드리지 않습니다.**
시크릿 회전·DB 스키마·외부 설정 변경은 코드만 되돌리는 것으로 복구되지 않을 수 있으므로
[배포 티어 계약](./pipeline-tiers.md)의 복구 한계와 별도 승인된 절차를 먼저 확인합니다.

## 운영자 감사 기록 보존

운영자 감사 이벤트는 읽기와 추가만 허용합니다. 별도 보존·폐기 정책이 승인될 때까지 자동 폐기를 보류합니다.
보존 기간, 만료 후 처리 방식, 사고·분쟁 중 처리 보류 조건은 정책 승인 과정에서 확정합니다.

## 릴리스 격리와 복구

보안 담당자 또는 최고운영자가 운영자 콘솔에서 스코프·패키지·버전을 확인하고, 사건 사유를 입력한 뒤
사용자 확인이 필요한 패스키로 격리하거나 해제합니다. 릴리스와 아카이브는 보존합니다. 응답이 유실되면
같은 작업을 다시 보내기 전에 대상 상태를 조회합니다. 감사 담당자 또는 최고운영자가 대상 ID, 실행자,
작업 종류와 성공 결과를 감사 이벤트에서 확인합니다.

- 첫 전환에서는 이전 인스턴스가 모두 빠졌는지 확인합니다. 이전 정책으로 발행된 공개 패키지 응답을 공유
  캐시에서 제거하거나, 마지막 이전 응답의 신선도 기간이 끝났는지 확인합니다. 이전 원본 응답의
  `max-age`는 60초이며, 중간 캐시의 TTL 덮어쓰기와 stale 제공 여부도 별도로 확인합니다.
- 전환 검증에는 대상 버전과 비교용 버전이 있는 전용 패키지를 사용합니다. 격리 후 목록에는 비교용 버전만
  남아야 합니다. 검색 결과의 최신 버전에 격리한 버전이 표시되지 않아야 하며, 대상 버전의 상세·manifest·신규
  ZIP 요청은 모두 404를 반환해야 합니다. 공개 ZIP은 프록시로 스트리밍하며, 운영 비공개 ZIP은
  격리 후 새 서명 URL로 리디렉션되지 않아야 합니다. 격리 전의 비공개 ZIP 요청은 303으로 응답하며
  이미 발급한 서명 URL은 발급 시점부터 최대 60초 유효합니다. 이미 내려받은 파일과 클라이언트에
  캐시된 사본은 남으므로 새 작업 디렉터리와 격리된 SwiftPM 캐시에서도 확인합니다.
- 익명 공개 목록·ZIP 응답의 `Cache-Control: public, no-cache, must-revalidate`와
  인증 정보를 제시한 요청 및 303 응답의 `private, no-store` 지시가 중간 캐시에서도 지켜지는지 확인합니다. 격리 전에 목록과 ZIP을 요청해
  캐시를 채우고, 격리 뒤 같은 URL을 다시 요청해 이전 응답이 제공되는지 확인합니다. 이 검증과 복원 확인은
  [P4 운영 검증](https://github.com/object-so/swiftregistry-io/issues/606)에 기록합니다.
  [격리 PostgreSQL HTTP 검증](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7266338462)은
  목록·상세·manifest·ZIP의 원본 응답 근거입니다.
- 해제 뒤에는 대상 릴리스의 조회·다운로드와 감사 이벤트를 확인합니다. 다른 버전의 결과도 함께 비교합니다.
  결과나 감사 기록이 예상과 다르면 전환을 중단하고 보안 담당자에게 사건 ID와 요청 시각을 전달합니다.
  전체 서명 URL, 세션 또는 자격 증명은 사건 기록에 남기지 않습니다.
- 격리 기록이 생긴 뒤 해당 테이블을 삭제하거나 격리를 검사하지 않는 API로 되돌리면 차단이 풀릴 수 있습니다.
  활성 격리 상태에서 이전 API를 복구 대상으로 사용하려면 해당 버전의 배포 차단이 별도로 유지되는지 먼저
  검증합니다. 이를 확인할 수 없으면 격리 행을 보존한 상태에서 차단을 유지하는 구성을 복구하거나 수정 버전으로
  전진 복구합니다. 실제 운영 검증과 복구 실행은 승인된 배포 범위에서 진행합니다.

## 백업과 복구

하루 한 번 PostgreSQL 덤프와 아티팩트가 호스트 밖(S3)으로 나갑니다. 백업이 멈추면 메일로 알림이 옵니다.

- 백업이 도는지: `systemctl --user list-timers swiftregistry-backup.timer`, 지난 실행은 `journalctl --user -u swiftregistry-backup`
- 백업이 온전한지: `restore-drill.sh`(프로덕션과 분리된 임시 컨테이너에 복원해 확인합니다. 프로덕션에는 쓰지 않습니다)
- 실제 복구·이전 객체 버전 선택·전환 전 대상 검사·복원 토큰 다운로드: [재해 복구 정본](./disaster-recovery.md)
- 백업 구성·예약·시크릿 보관 요건: [백업 문서](./backup.md)

## 워커의 웹훅과 알림 메일

운영 Compose에서 두 작업을 모두 등록하려면 worker에도 API와 같은 pepper 파일(`TOKEN_HASH_PEPPER_FILE`)과 메일 설정(`MAIL_PROVIDER`, `MAIL_FROM`, `APP_ORIGIN`, SMTP 또는 SES 설정과 읽기 전용 `/run/mail`)을 전달합니다.
`webhook-delivery`는 pepper가 있으면 등록되고, `notification-email`은 메일 전송기가 구성될 때 등록됩니다(기본값 `disabled`).

이메일 인증 메일과 비밀번호 재설정 메일은 이 두 작업과 별개로 API가 보냅니다. v0.15.0부터 v0.19.8까지는 요청이 202여도 두 메일이 발송되지 않습니다. `e5caa64`에서 고쳤지만 2026-12-25 현재 배포하지 않았습니다. 운영 수신은 확인하지 않았습니다.

## 실제 전송량 수집 준비

[#585](https://github.com/object-so/swiftregistry-io/issues/585)의 실제 전송량 수집은 기본값으로 꺼져 있습니다. 수집을 켜도 청구 전환 시각이 없으면 기존 산정이 유지됩니다.

- Compose에서는 승인된 배포 환경에서 `REGISTRY_TRANSFER_CAPTURE=true`를 설정합니다. Caddy가 `transfer_spool`에 쓰고 워커는 같은 볼륨을 읽기 전용으로 마운트합니다. Caddy의 인증서 볼륨과 분리합니다.
- Helm에서는 같은 네임스페이스에서 두 Pod가 함께 마운트할 수 있는 기존 `ReadWriteMany` PVC를 `transferSpool.existingClaim`에 지정합니다. 게이트웨이는 교체 중 두 인스턴스가 같은 파일을 쓰지 않도록 `Recreate`를 사용합니다. 워커 마운트에는 `readOnly`를 적용합니다.
- 파일의 현재 이름은 `deliveries.log`입니다. 로그 회전은 Caddy가 처리하고, 워커는 PostgreSQL의 `download_delivery_spool_checkpoint`를 갱신합니다. 백업·복구에서 로그와 체크포인트를 함께 보존합니다.
- 배포 확인에는 공개·비공개 GET, 부분 전송, HEAD 제외, 파일의 워커 읽기 전용 여부, 회전 뒤 체크포인트 전진, 잘못된 파일 또는 유실 감지가 포함됩니다. 파일 유실 경보가 나면 보존된 파일과 체크포인트를 대조합니다. 이벤트가 누락된 상태에서 청구 전환 시각을 등록하지 않습니다.

청구 전환은 수집 상태, 고정 Linux 이미지 결과와 운영 승인을 확인한 뒤 별도로 수행합니다.

수집 준비를 검토할 때는 현재 배포의 검증 시작 시각을 UTC로 전달합니다. 아래 명령은 전환 시각을 쓰지 않습니다.

```bash
swiftregistry admin download-billing-cutover --verified-since "$VERIFIED_SINCE_UTC"
```

- 워커가 최근 두 수집 주기 안에 로그 끝까지 읽었고, 검증 시작 뒤 공개와 비공개 경로의 실제 전송이 각각 원장에 기록돼야 합니다.
- 운영 승인에 기록된 미래의 UTC 10분 경계를 `--effective-at`으로 지정하고, 실제 등록할 때만 `--execute`를 붙입니다. 등록된 시각을 덮어쓰거나 지울 수 없습니다.
- 전환 뒤 수집이 중단되거나 아직 처리하지 못한 로그가 있으면 자동 초과요금 발행과 수납이 멈춥니다. 기존 체크포인트에서 수집을 정상화한 뒤 새 발행과 수납의 상태를 확인합니다.

## 인증서

TLS 인증서는 Caddy가 자동으로 발급하고 갱신합니다. 사람이 갱신할 일은 없고, 확인만 합니다.

- **만료일과 발급자**: `deploy-prod.sh smoke`가 호스트마다 인증서에 호스트 이름이 들어 있는지와 남은 날수를 출력합니다.
  남은 날수가 기준(기본 30일)보다 적으면 실패합니다.
- **발급·갱신 기록**: `deploy-prod.sh logs caddy`에서 발급과 갱신의 성공·실패를 봅니다.
- 인증서와 계정 키는 Caddy의 데이터 볼륨에 있습니다. 이 볼륨을 지우면 다시 발급받아야 하고, 발급 횟수 한도(주당 5회)에
  걸릴 수 있습니다. `deploy-prod.sh down`은 볼륨 삭제 플래그를 거부합니다.
- 갱신이 실패하는 흔한 원인은 DNS가 이 호스트를 가리키지 않는 것입니다(다음 절).

## 공인 주소와 DNS

이 호스트의 공인 주소는 **고정이 아닙니다**(2026-10-11 소유자 확인). 주소가 바뀌면 호스트 이름들의 A 레코드가 옛 주소를
가리켜 서비스가 끊기고 인증서 갱신도 실패합니다. 그래서 5분마다 현재 주소와 DNS를 비교해, **다를 때만** 레코드를 고칩니다.

- 스크립트: `scripts/route53-ddns.sh`. 두 곳에서 공인 주소를 조회해 서로 같을 때만 믿고, 영역별로 레코드를 비교합니다.
- 유닛: `infra/systemd/swiftregistry-ddns.{service,timer}`(systemd 사용자 타이머).
- 권한: 전용 IAM 사용자(`infra/aws/ddns/template.yml`). 정해진 이름의 **A 레코드를 UPSERT**하는 것만 할 수 있습니다.
  다른 이름, 다른 유형(MX·TXT 등), 삭제는 거부됩니다 — 이 자격증명이 인터넷에 노출된 호스트에 있기 때문입니다.

### 호스트의 배치

- 스크립트 사본: `~/.local/share/swiftregistry/route53-ddns.sh`(백업 스크립트와 같은 디렉터리, 같은 이유).
- 영역과 레코드 목록: `~/.config/swiftregistry/ddns.env`(시크릿이 아닙니다). `DDNS_ZONES="…"`처럼 값 전체를 큰따옴표로
  감쌉니다 — 영역 사이가 공백이라, 따옴표가 없으면 셸에서 읽을 때 첫 영역만 처리됩니다(오류 없이).
- 자격증명: `~/.config/swiftregistry/ddns-credentials`(0600, AWS 자격증명 파일 형식). 유닛이 이 파일만 읽게 합니다.
- 호스트 이름을 추가하거나 빼면 세 곳을 함께 고칩니다: `ddns.env`, IAM 사용자의 허용 이름(스택 매개변수), 프로덕션 환경 파일.

### 설치와 갱신

🔴 **새 호스트에 처음 설치할 때는 먼저 소유자의 승인을 받습니다.** 이 타이머는 프로덕션의 DNS 레코드를 쓰는 작업입니다.
이 문서는 절차를 적은 것이지 설치의 승인이 아닙니다 — 2026-10-11의 승인은 그때의 호스트에 설치하는 일에 대한 것이었습니다.
에이전트는 승인 없이 아래 명령으로 타이머를 새로 켜지 않습니다. 이미 설치된 호스트에서 스크립트·유닛을 같은 동작의 새
판으로 갱신하는 일은 해당 변경의 PR이 승인된 범위 안에서 합니다.

새 호스트에 처음 설치할 때와, 스크립트나 유닛이 바뀌어 갱신할 때 같은 순서입니다. 호스트의 저장소 체크아웃 안에서
실행합니다. `<커밋>`은 설치할 `main`의 커밋입니다 — 체크아웃 자체는 옮기지 않고 그 커밋에서 파일만 꺼냅니다.

```bash
git fetch origin
mkdir -p ~/.local/share/swiftregistry ~/.config/systemd/user
git show <커밋>:scripts/route53-ddns.sh > ~/.local/share/swiftregistry/route53-ddns.sh
chmod 755 ~/.local/share/swiftregistry/route53-ddns.sh
git show <커밋>:infra/systemd/swiftregistry-ddns.service > ~/.config/systemd/user/swiftregistry-ddns.service
git show <커밋>:infra/systemd/swiftregistry-ddns.timer > ~/.config/systemd/user/swiftregistry-ddns.timer
systemctl --user daemon-reload
systemctl --user enable --now swiftregistry-ddns.timer
```

- **linger**: `loginctl show-user "$USER" -p Linger`가 `Linger=yes`여야 로그인하지 않아도 타이머가 돕니다.
  아니면 `sudo loginctl enable-linger "$USER"`로 켭니다.
- **처음 설치할 때만**: 위 «호스트의 배치»의 두 파일(`ddns.env`, `ddns-credentials`)을 먼저 만듭니다. 자격증명은
  `infra/aws/ddns/template.yml`로 만든 전용 사용자의 액세스 키입니다. 만든 뒤 **반드시**
  `chmod 600 ~/.config/swiftregistry/ddns-credentials`를 실행합니다 — 파일을 그냥 만들면 보통 다른 계정도 읽을 수 있는
  권한이 됩니다. 유닛은 이 파일의 소유자가 실행 사용자가 아니거나 권한이 0600(또는 0400)이 아니면 실행을 거부합니다.
- 설치한 뒤 한 번 직접 돌려 봅니다: `systemctl --user start swiftregistry-ddns.service`, 그리고 아래 «확인».

백업 타이머(`swiftregistry-backup`)도 같은 방식으로 설치합니다 — 스크립트 두 개(`backup-prod.sh`, `restore-drill.sh`)와
유닛 두 개를 같은 자리에 꺼내고 `swiftregistry-backup.timer`를 켭니다.

### 확인

- 타이머가 걸려 있는지: `systemctl --user list-timers swiftregistry-ddns.timer`에 다음 실행 시각이 보여야 합니다.
- 지난 실행: `journalctl --user -u swiftregistry-ddns`. 주소가 그대로면 «모든 영역이 이미 최신»이 남습니다.
  **영역이 전부 나오는지** 봅니다(영역마다 «영역 …» 줄이 하나씩 있어야 합니다).
- 바꾸지 않고 비교만 하려면 유닛이 아니라 **스크립트를 직접** 한 번 실행합니다. 유닛과 **같은 비운 환경**으로 돌립니다 —
  셸에 다른 AWS 자격증명이 올라와 있으면 AWS CLI가 그것을 파일보다 먼저 쓰기 때문에, 그대로 실행하면 관리자 신원으로
  «정상»이 나오고 타이머가 쓰는 전용 자격증명의 문제(만료, 권한)는 가려집니다.

  ```bash
  ( set -a; . ~/.config/swiftregistry/ddns.env; set +a
    env -i PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin HOME="$HOME" \
      AWS_SHARED_CREDENTIALS_FILE="$HOME/.config/swiftregistry/ddns-credentials" AWS_CONFIG_FILE=/dev/null \
      AWS_EC2_METADATA_DISABLED=true DDNS_ZONES="$DDNS_ZONES" TTL="${TTL:-}" DRY_RUN=1 \
      ~/.local/share/swiftregistry/route53-ddns.sh )
  ```

  `systemctl --user set-environment DRY_RUN=1`처럼 사용자 관리자에 값을 넣지 않습니다. 예약 실행은 환경을 비우고 필요한
  값만 넘겨 돌기 때문에 영향이 없지만, 남겨 둔 값은 다른 유닛에 전해집니다.

DDNS가 실패하는 동안에는 따로 알림이 오지 않습니다. 주소가 실제로 바뀐 뒤에 실패하면 서비스가 끊기는 것으로 드러납니다.

## 디스크 기준

배포 빌드 전에 루트 파일시스템 여유가 15GB 미만이면 `deploy-prod.sh`가 `docker builder prune -f`로 빌드 캐시를 회수하고 다시 잽니다. 그래도 15GB 미만이면 스택을 건드리지 않고 중단합니다(2026-11-03 사용자 결정). 2026-11-02의 빌드 한 번은 약 2GB를 더 썼고, 2026-10-31에는 빌드 뒤 여유가 4.2GB까지 줄었습니다. 회수 범위는 `docker builder prune`의 빌드 캐시까지입니다. 볼륨, 백업, 실행 중인 서비스의 이미지는 회수 대상이 아닙니다. 이 호스트는 다른 저장소의 CI와 Docker 데몬을 공유하므로 `docker image prune`이나 `docker system prune`을 쓰지 않습니다. 에이전트는 자동 캐시 회수가 발생할 조건이면 배포를 시작하지 않습니다. [공용 러너 정책 D29](../../intent/org-transfer-and-backlog/spec.md#실행-결정과-위임-이력)를 따릅니다.

## 결제 live 전환 인계

사용자 승인 전에는 API·worker 모두 `BILLING_ENABLED=false`, `BILLING_ALLOW_LIVE` 미설정을 유지한다.
검증은 테스트 키와 일회용 DB로만 한다. live 전환 전에 테스트 customer/billing key,
`billing_payment_attempts`, `billing_webhook_events`, `job_runs`의 `billing-renewal-attempt` 기록이
운영 결제 데이터와 분리되었는지 확인한다. 기존 운영 데이터나 attempt를 일괄 삭제하지 않는다.
승인 후 API·worker에 같은 결제 환경변수와 시크릿 파일을 연결하고 전환한다.
갱신 로그의 processed/succeeded/failed, oldest_overdue_period_end와 `billing.renewal` 감사를 확인한다.
실패는 24시간 간격으로 같은 orderId를 재사용하며 만료 후 3일에 재시도를 멈춘다.
중지할 때는 두 서비스의 결제를 비활성화하고 재기동한다. 이는 진행 중인 외부 청구를 취소하거나
이미 성공한 결제를 환불하지 않으므로, 미완료 attempt는 결제사 내역과 대조한 뒤 처리한다.
키·결제사 응답 본문을 로그나 인계 기록에 남기지 않는다.

### 운영자 결제 취소와 결과 확인

최고운영자는 결제 시도 UUID로 거래와 잔액을 조회한 뒤 금액·사유를 입력하고 패스키로 재인증합니다.
잔액 전체 또는 그 일부를 원 단위로 요청할 수 있습니다. 취소 요청과 감사 기록을 먼저 저장합니다.

- 승인된 운영 환경에서만 API에 `OPERATOR_PAYMENT_LIVE_CANCEL_ENABLED=true`를 전달합니다.
  설정이 없으면 실결제 취소 요청을 받지 않습니다.
- 응답이 유실되면 같은 결제 시도 UUID를 다시 조회해 기존 작업 ID의 결과를 대사합니다. 대사는 결제사 조회만 사용하며 취소를 다시 전송하지 않습니다.
  취소 확인 후에는 내부 정산 상태가 갱신됐는지 결제를 다시 조회합니다.
- 접수 시각(`createdAt`)부터 30분이 지나면 최고운영자가 대기 작업 ID를 확인하고 사유를 입력한 뒤 패스키로 종결을 요청합니다.
  작업이 없으면 404, 30분 전이거나 이미 끝났거나 결제사 자격이 접수 때와 다르면 409입니다. 결제 상태를 다시 조회하고 필요하면 새로 인증합니다.
- 요청 감사(`operator.payment.cancellation-closure-requested`)가 커밋된 뒤 결제사를 조회합니다.
  취소가 확인되면 재전송 없이 대사합니다. 유효한 조회에 같은 참조가 전혀 없으면 조직별 결제 잠금을 얻은 뒤 수행자와 세션, 최고운영자 권한, 증명 기한을 다시 확인합니다.
  이 확인을 통과해야 미적용 취소를 거부로 종결합니다(`operator.payment.cancellation-closed-unapplied`).
  권한이 사라지거나 기록 중 기한이 지나면 대기 상태를 유지합니다. 같은 작업 ID로 확인하고 권한이 있는 최고운영자가 새 증명으로 종결을 요청합니다.
  조회 실패·결제 없음·검증 불일치·미완료 참조는 200과 `pending`으로 남습니다. 대사로 다시 확인합니다.
- 대기 중에는 새 취소를 요청할 수 없습니다. 종결 뒤에도 원 요청이 늦게 반영될 수 있으므로 잔액을 다시 확인합니다.
  기존 잔액과 결제사 잔액이 다르면 새 취소는 전송 전에 거부되고 결제 재대사가 예약됩니다. 작업 ID로 요청과 결과 감사를 대조합니다.
  운영 기록에는 카드 정보, 결제사 응답 본문, 자격 증명을 남기지 않습니다.
