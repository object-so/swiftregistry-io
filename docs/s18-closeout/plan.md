# s18 배포 이력과 남은 수용 조건

[s17](../s17-closeout/plan.md)에서 남긴 운영자 결함 4건, 시험 공백, 웹 관찰 11건을 검토하고 v0.19.6을 배포했다.
v0.19.7 배포는 중단됐고 v0.19.8 배포를 마쳤다. 별도로 계획한 운영 MinIO 이미지 교체는 보류 상태다.
상위 추적은 [로드맵 #1](https://github.com/object-so/swiftregistry-io/issues/1)이다.

이 문서는 2026-12-23에 작성했다. 근거는 커밋, CI 실행 번호, 로컬 작업 원장이다. 작업 원장은 저장소에 올리지 않으므로 링크 없이 인용한다.
아래의 최초 계획과 과거 브랜치 목록은 각각 기록한 날짜를 기준으로 읽는다.

## 2026-12-27 현재 범위

처음 대조한 이슈 21건 중 #646은 app 유지와 전환 연기를 결정하고 종료했다.
다시 조회한 열린 이슈는 20건, 열린 PR은 0건이다. 열린 이슈의 확인란 304개 중 157개에 표시가 있었다.
마일스톤 15의 열린 이슈 2건은 목록과 일치했다. 마일스톤 16은 REST 집계 1건과 달리
해당 마일스톤의 열린 목록은 비었고, GraphQL에서도 열린 이슈와 PR이 각각 0건이었다.
아래 표는 이번에 확인한 근거와 남은 조건을 나눠 기록한다. 확인란 수는 수용 판정을 대신하지 않는다.
[12월 24일의 18건](#열린-이슈-18건) 이후 결정 이슈 세 건이 추가됐다.

- v0.19.6은 배포했다. v0.19.7은 태그와 릴리스를 만들었지만 배포를 마치지 못했다. v0.19.6 웹을 복구하고 v0.19.8을 배포한 결과는 [6단계](#실행-순서)에 있다. 이 기록은 후속 변경을 포함하지 않는다.
- [기존 두 develop CI와 새 로컬 시험](../p4-validation/acceptance-ledger.md#2026-12-27-실행-근거-대조)의 범위가 다르다. 새 서버 변경은 실제 PostgreSQL에서 다시 확인해야 한다. 이번에는 승급, 태그, 운영 변경과 배포를 하지 않았다.
- [현행 호스트 유지 결정](../p2-host-org/infra-transition.md#현행-호스트-유지-결정)을 적용한다. 12월 23일의 배포 권한과 당시 계획은 이후 승급·배포에 적용하지 않는다. 아래의 외부 조건은 해당 작업을 다시 승인할 때 확인할 항목이다.

| 이슈 | 확인한 범위 | 남은 조건과 재검토 시점 |
| --- | --- | --- |
| [#1](https://github.com/object-so/swiftregistry-io/issues/1) | s18 배포 기록, P2·P3·P4 근거와 열린 이슈 대조 | 하위 수용, 미릴리스 변경, 보안 경고와 최종 자원 정리. 마일스톤 16의 집계와 열린 목록 차이도 확인해야 한다. |
| [#118](https://github.com/object-so/swiftregistry-io/issues/118) | Enterprise 설치 기록과 [미러 자동 수집 제외](https://github.com/object-so/swiftregistry-io/issues/118#issuecomment-8018747566) | 승인된 게이트웨이의 CONNECT·TLS·거부와 #124 확인 |
| [#124](https://github.com/object-so/swiftregistry-io/issues/124) | 복구 드릴의 정상·손상·중단 결과 | 운영 원본 MinIO 정책·ACL, 키 복구, 승인한 복구 목표와 실제 데이터 손실·복귀 시간 |
| [#580](https://github.com/object-so/swiftregistry-io/issues/580) | 호스트·조직 권한 조합과 결제 회귀 | #585 결제사 시험과 #587 전환·복귀 조건 |
| [#585](https://github.com/object-so/swiftregistry-io/issues/585) | 결제 실패 제목, 조직별 결제·재시도 단언과 환불 안내 | 실제 시험 상점의 결제 대사, 계량 지연·중복 및 반영 시각 |
| [#587](https://github.com/object-so/swiftregistry-io/issues/587) | app 유지. 지연 웹훅과 역할 회수, 가입·초대 화면 회귀 | 재개 전 일부 DNS 반영, 구·신 버전 공존, 로그인·결제 복귀와 중단 경보를 실제 경로에서 확인 |
| [#588](https://github.com/object-so/swiftregistry-io/issues/588) | 로그인·계정·운영자별 영향과 거부 조건 분리 | #589·#590의 공급자 검증과 #593~#595의 운영 기준 |
| [#589](https://github.com/object-so/swiftregistry-io/issues/589) | 공급자 미설정, 취소와 가입 제한 동작 | GitHub·Google 시험 앱의 등록된 콜백과 동의, 실제 로그인 |
| [#590](https://github.com/object-so/swiftregistry-io/issues/590) | 재인증·마지막 자격 보호와 모의 연결 경로 | 실제 공급자의 연결·해제·동의 철회와 실패 복구 |
| [#593](https://github.com/object-so/swiftregistry-io/issues/593) | 6개 역할과 12개 동작의 현재 권한, 기존 CI의 회수 경합 | 권한 예외, 정기 검토 주기, 퇴사·회수 실패 경보와 인계 |
| [#594](https://github.com/object-so/swiftregistry-io/issues/594) | 관리자 시안 10개 메뉴와 실제 5개 섹션 구분, 감사 내보내기 작업 ID | 전용 호스트, 미연결 메뉴의 권한과 API, 감사 보존·폐기 기준 |
| [#595](https://github.com/object-so/swiftregistry-io/issues/595) | [취소 종결 시 재인가와 로그인 거부 시험](../p3-auth/impact-and-rollback.md#미적용-취소의-종결과-대사) | 새 DB 경합 시험 실행, 결제사 대사, 격리·복구 효과와 경보 수신 |
| [#596](https://github.com/object-so/swiftregistry-io/issues/596) | 시험 단언, 두 CI의 실행 식별자와 회수 단계 대조 | #602·#605~#607의 운영 수용 및 미실행 항목 |
| [#602](https://github.com/object-so/swiftregistry-io/issues/602) | 스캔 예외의 키, 대상 패키지와 기존 만료일 검사 | 예외 만료 전 재검토. 운영 스캐너, 경보 수신·응답과 MinIO 교체 확인 |
| [#605](https://github.com/object-so/swiftregistry-io/issues/605) | 배포 태그와 스킬 6개 대조, 설치·실패·취소 후 회수 기록 | GHCR 이미지로 CLI 실행과 실제 JFrog 연결 |
| [#606](https://github.com/object-so/swiftregistry-io/issues/606) | [자동 미러 수집 제외](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-8018746944), 복원·캐시 모의 결과 | 실제 조직의 수동 미러 진단, 계량·한도·경보, 성능 목표와 복구 실측 |
| [#607](https://github.com/object-so/swiftregistry-io/issues/607) | [원본 ZIP과 시안 재대조](../p4-validation/design-and-closeout-evidence.md#2026-12-27-시안-재대조), 404 누락 24건 재캡처 | 미대응 상태, 보호 화면과 실제 운영자 호스트, 과거 시안 실행의 자원 회수 근거 |
| [#627](https://github.com/object-so/swiftregistry-io/issues/627) | 보관소를 신설하지 않고 운영 전환 보류 | 전환 재개 전 보호된 저장소와 역할·키·보존 승인, 이전 버전 복원과 체크포인트 일치 확인 |
| [#646](https://github.com/object-so/swiftregistry-io/issues/646) | 대안 (나) 채택으로 결정 이슈 종료. app을 유지하고 console·admin 전환 연기 | 전환을 다시 제안하면 순서와 패스키 복구, 결제 콜백, 되돌림을 재검토 |
| [#647](https://github.com/object-so/swiftregistry-io/issues/647) | app 종료일 없음. 종료 기한 설정을 바꾸지 않음 | 전환 일정을 정할 때 초대·세션과 미완료 복구, 기존 패스키 의존 계정을 확인 |
| [#648](https://github.com/object-so/swiftregistry-io/issues/648) | 현행 연락 체계 유지. 새 담당자와 수신처를 지정하지 않음 | 전환 일정이나 연락 경로가 바뀌면 중단 권한자·대리자와 시험 경보 수신·응답을 확인 |

## 2026-12-23 사용자 결정

사용자가 2026-12-22~23에 채팅에서 고른 결정이다. 계획 승인과 실행 시작은 2026-12-23이다. s17과 같이 goal을 등록하지 않고 진행한다.

| 주제 | 결정 |
|---|---|
| 도구 | Codex gpt-6.3-astra/medium은 구현, Claude Opus는 오케스트레이션·검증·git, Claude Fable은 문서·대조를 맡는다 |
| 스킬 | 원인 조사·시험 우선 개발·완료 전 검증, 코드 검토와 보안 검토, 웹 시험과 화면 캡처, 한국어 문체 점검을 모두 쓴다 |
| 범위 | 운영자 결함 C1~C4, 시험 공백 보강, 웹 관찰 11건, #607 추가 캡처를 모두 처리한다 |
| 배포 | 이 계획 범위의 v0.19.6과 v0.19.7은 [AGENTS.md](../../AGENTS.md) 6절 검사를 통과하면 자율로 승급·태그·배포한다 |
| C2 대기 취소 | 접수 30분 뒤 최고운영자가 패스키 재인증으로 거부 종결한다. 자동으로 다시 전송하지 않는다 |
| C3 엣지 | 두 단건 조회 경로를 운영자 호스트에서 연다 |
| MinIO | 사용자가 `read:packages` 권한을 추가한다. 백업을 확인한 뒤 앱과 분리해 v0.19.7로 교체한다 |
| 미러 자동 수집 | 채택하지 않는다. 수동 CLI 미러가 정식 경로다 |
| 위임 실패 | Claude Opus가 이어서 수행하고 원장에 적는다 |
| 컴파일 signal 9 재발 | 저장소에서 메모리 사용을 줄인다. 공용 러너와 컨테이너 한도는 바꾸지 않는다 |

C2와 C3은 [운영자 역할·동작 표](../p3-auth/operator-role-action-menu-api.md) 4절의 결함 번호다.

## 실행 순서

- [x] 1 develop CI 복구. [CI 50457145349](https://github.com/object-so/swiftregistry-io/actions/runs/50457145349)의 server 실패는 시험 실패가 아니라 컴파일 중 signal 9였다(job 155688251209 로그). `gh run rerun 50457145349 --failed`를 1회 실행했고 attempt 2가 성공했다. 12-23에 재발해 5단계에서 원인을 확정하고 고쳤다.
- [x] 2 운영자 결함 C1~C4(#595). 엣지 허용 목록에 단건 조회 두 경로를 넣었다([7ab85a8](https://github.com/object-so/swiftregistry-io/commit/7ab85a8)). 패스키 확인 뒤의 업무 거부를 404·409로 구분하고, 미적용 취소를 접수 30분 뒤 거부로 종결하는 동작과 감사 대상 ID를 넣었다. 종결은 결제사를 조회만 하고 취소를 다시 전송하지 않는다([926a91d](https://github.com/object-so/swiftregistry-io/commit/926a91d)). 검토에서 나온 2건을 반영했다([8631b8a](https://github.com/object-so/swiftregistry-io/commit/8631b8a)). 계획에 없던 마이그레이션 `AllowPendingOperatorPaymentAudit`를 넣었다. 감사 테이블 제약이 대기 상태를 막아 기존 결제 취소와 대사가 항상 실패했기 때문이다. Linux(swift:6.1, 6GB)에서 XCTest 172건 실패 0(skip 1)을 확인했다. 보안 검토에서 새 HIGH·MEDIUM은 0건이었다(정적 읽기). develop 병합은 [877dd9d](https://github.com/object-so/swiftregistry-io/commit/877dd9d)다.
- [x] 3 시험 공백 보강(#587 #593 #595). 명세 S-01~S-16을 시험 15개 추가와 기존 시험 1개 확장으로 구현했다([8db5c54](https://github.com/object-so/swiftregistry-io/commit/8db5c54)). 운영 코드를 일부러 틀리게 바꾼 37건을 새 시험이 모두 잡았다. Linux 전체 실행에서 XCTest 1317건 중 5건이 실패했다. 4건은 시험 하네스 환경 문제였고 1건은 간헐 실패였다. 간헐 실패는 초대 만료 시험이 마이크로초 경계에 걸리던 기존 문제이며 고쳤다([ac1480f](https://github.com/object-so/swiftregistry-io/commit/ac1480f)). 하네스를 보정한 뒤 해당 시험 97건과 4건이 통과했다. MCP 서버의 hono를 4.13.26으로 올렸다([f9cbf3c](https://github.com/object-so/swiftregistry-io/commit/f9cbf3c), MCP 시험 26건 통과). develop 병합은 [6790470](https://github.com/object-so/swiftregistry-io/commit/6790470)이다. 시험 이름은 [조합표](../p2-host-org/host-auth-org-role-matrix.md)와 [운영자 역할·동작 표](../p3-auth/operator-role-action-menu-api.md)에 있다.
- [x] 4 웹 관찰 11건과 #607 캡처. 11건 가운데 8건(1, 2, 4, 7, 8, 9, 10, 11)을 고쳤다([870428c](https://github.com/object-so/swiftregistry-io/commit/870428c)). 3번은 이미 해결돼 있었고, 5번은 재현되지 않았고, 6번은 설계 의도였다. 11번의 issuer 상한 불일치(계약 2048, 서버 4096)는 v0.19.7에서 고친다. 캡처 중 대화상자 세 개가 화면 왼쪽 위에 열리는 결함을 새로 찾아 고쳤다([e984ad7](https://github.com/object-so/swiftregistry-io/commit/e984ad7)). 웹은 lint 통과, 단위 1349건 통과, e2e 632건 통과(870428c 기준)였다. 대화상자 e2e 12건은 수정 전 실패, 수정 뒤 통과였다. 캡처는 33화면×3언어×2테마를 1280 폭, 모션 감소, 기본·hover·focus·열림 상태로 찍었다. 390 폭 웹훅 3장과 운영자 화면 12장(개발 서버와 모의 API)도 찍었다. 넘침과 잘림은 0건이었다. develop 병합은 [007f3bb](https://github.com/object-so/swiftregistry-io/commit/007f3bb)다.
- [x] 5 v0.19.6 승급·배포(2026-12-24). 2~4단계를 develop에 병합하고 버전과 CHANGELOG를 올렸다([5acc084](https://github.com/object-so/swiftregistry-io/commit/5acc084), push 완료). 병합본은 Linux 전체 XCTest 1317건 실패 0(skip 21), Swift Testing 591건 통과였다. skip 21건은 S3·Redis·메일·실제 SwiftPM·브라우저·성능처럼 별도 환경이 있어야 실행되는 연동 시험이다. Python·MCP 시험 통과, `gen:api` 차이 0, swiftformat 위반 0도 확인했다. [develop CI 51332292471](https://github.com/object-so/swiftregistry-io/actions/runs/51332292471)은 docker-build만 실패했다. 웹 이미지의 Debian `libc6`에 새로 등록된 CVE-2026-146838(HIGH)이 원인이고 Debian 13 수정판은 없다. 사용자가 2027-01-23까지의 한정 예외를 승인해 [59e8e97](https://github.com/object-so/swiftregistry-io/commit/59e8e97)에 넣었고([검사 문서](../vulnerability-scanning.md)), 다음 [CI 51360408824](https://github.com/object-so/swiftregistry-io/actions/runs/51360408824)는 server에서 signal 9가 재발해 실패했다. 러너의 커널 기록에서 컨테이너 6GB 한도 초과를 확인했고, 테스트 빌드의 동시 컴파일을 2개로 줄였다([cd39c2c](https://github.com/object-so/swiftregistry-io/commit/cd39c2c), 최대 메모리 5.19GiB에서 3.37GiB, 시간 341초에서 355초). 배포 대상은 develop 병합 [785a75a](https://github.com/object-so/swiftregistry-io/commit/785a75a)로 바뀌었다. [develop CI 51377634546](https://github.com/object-so/swiftregistry-io/actions/runs/51377634546), [main CI 51420319380](https://github.com/object-so/swiftregistry-io/actions/runs/51420319380), 서명 태그 v0.19.6, [release 51458966542](https://github.com/object-so/swiftregistry-io/actions/runs/51458966542)가 모두 성공했다. lilith 배포 뒤 스모크 26건이 통과했고 healthz는 0.19.6, readyz는 s3·database·redis가 ok였다. registry 호스트의 관리 API 8개 경로는 404, app 호스트는 401로 응답했다.
- [ ] 6 v0.19.7과 MinIO 교체. 2026-12-24 사용자 결정으로 v0.19.7에 인증 후속 수정을 넣었다([6e1a6b4](https://github.com/object-so/swiftregistry-io/commit/6e1a6b4), [4ce5c45](https://github.com/object-so/swiftregistry-io/commit/4ce5c45)). 사용자와 연결된 토큰의 토큰 목록·폐기와 미러 쓰기에서 현재 소유자인지 다시 확인하고, 재인증 뒤 거부된 운영자 작업에서도 패스키 사용 횟수를 보존하며, SSO issuer 상한을 서버·계약·화면 모두 2048바이트로 맞춘다. 상한을 4096으로 올리는 안은 고유 색인의 한도(2704바이트) 때문에 첫 로그인이 실패해 취소했다. 운영의 SSO 설정과 사용자 연결 토큰은 모두 0건이다(12-24 읽기 전용 집계). 사용자 연결 토큰의 미러 목록·진단 조회는 바꾸지 않았다. Linux 전체 XCTest 1321건 실패 0(skip 21), Swift Testing 591건, 웹 단위 1349건이 통과했다.
  MinIO는 게시 workflow를 main에서 실행했다([실행 51310172227](https://github.com/object-so/swiftregistry-io/actions/runs/51310172227), 성공). 새 이미지의 digest는 `sha256:6b98d1cca0a807211ce5a77ce56cdb005894127c57076b568c04fe0ff8bfe3ac`이고 HIGH·CRITICAL 취약점은 0건이다. 이미지 비교, 운영 호스트에 미리 받기, pin 변경은 GHCR 읽기 권한(`read:packages`)이 있어야 하며 사용자 조치를 기다린다. 권한이 생기기 전에 v0.19.7이 나가면 MinIO는 다음 버전에서 바꾼다.
  2026-12-24~25 결과: v0.19.7은 태그와 GitHub Release를 만들었지만 운영 배포가 중간에 끊겨 완료하지 않았다. 사용자 결정에 따라 v0.19.6 웹을 복구한 뒤 v0.19.8([d23ce86](https://github.com/object-so/swiftregistry-io/commit/d23ce869d52f16785dd71b4734a628b3702833cf))을 한 번에 배포했다. 2026-12-25 00:24 UTC에 끝났고 스모크 26건이 통과했다. MinIO 교체는 GHCR 읽기 권한이 없어 하지 않았다.
- [ ] 7 기록 정합과 종료. 미러 자동 수집 미채택을 #606·#118에 기록했다. 새 근거와 미실행 항목은 이슈별로 구분한다. 수용 근거가 모두 갖춰진 이슈만 닫는다. 마일스톤 16의 집계 차이와 현재 원격 브랜치 목록을 위에 기록했다. main에 들어간 작업 브랜치는 SHA를 기록하고 지운다. 실행 자원(터미널, 컨테이너, 볼륨)이 0개인지 확인한다. 이 문서와 [실행 런북](../../AGENTS.md)·[Claude 지침](../../CLAUDE.md)의 계획 경로 갱신은 이 단계에 속한다.

## v0.19.9 배포 계획(승인 전)

v0.19.8까지의 자율 배포 승인은 v0.19.9에 적용되지 않는다. 버전 번호, 태그, 운영 배포는 사용자 승인을 받은 뒤 진행한다.
순서와 확인 방법은 [배포와 유지보수 계획](../operations/maintenance.md#정기-릴리스와-핫픽스)을 따르고, 여기에는 이번 릴리스에만 해당하는 내용을 적는다.

- **배포해야 하는 이유**: v0.15.0~v0.19.8은 이메일 인증 메일과 비밀번호 재설정 메일을 보내지 못한다(`e5caa64`, `e8b080d`에서 수정).
- **함께 나가는 변경**: 익명 오류 응답의 캐시 지시, 이름이 같은 패키지를 먼저 보여 주는 검색, 언어별 404, 긴 패키지 이름의 화면 넘침, 역할 변경 거부의 404·409 구분. 전체 목록은 [CHANGELOG](../../CHANGELOG.md)의 `[Unreleased]`에 있다.
- **운영 변경 없음**: 마이그레이션, 운영 Compose, 배포·백업·GC 스크립트는 `d23ce86` 이후 바뀌지 않았다(파일 목록으로 확인). 시크릿 회전과 MinIO 교체는 포함하지 않는다.
- **시기**: artifacts 호스트의 인증서는 2027-01-29에 만료되어 2026-12-30 무렵 스모크의 30일 기준에 걸린다. 그 전에 배포하거나 갱신을 확인한 뒤 배포한다. libc6 예외가 끝나는 2027-01-23 전에 승급을 마친다.
- **릴리스 커밋**: `Version.swift`를 0.19.9로 올리고 CHANGELOG의 `[Unreleased]`를 `[0.19.9]`로 바꾼다. `[Unreleased]`의 Helm `web.appHost` 형식 제한은 Helm 사용자에게 호환성 변경이므로 버전 번호를 함께 확인한다.
- **배포 뒤 확인**: `/healthz`가 0.19.9인지, 익명 404에 재검증 지시가 있는지, 없는 주소가 언어별 404인지 본다. 재설정 메일의 실제 수신은 소유자가 본인 계정으로 확인한다. 운영에서 메일을 받은 기록은 아직 없다. 다음 정기 백업의 성공도 확인한다.
- **되돌림**: 배포 중 실패는 컨트롤러가 이전 커밋으로 복구한다. 성공을 확정한 뒤의 회귀는 수정 버전을 새로 내보낸다. v0.19.8로 되돌리면 메일 발송이 다시 멈춘다. 이전 태그를 다시 배포하는 절차는 문서에 없으므로 소유자 승인이 필요하다.

## 열린 이슈 18건

s17의 2026-12-19 대조 표를 옮기고 s18에서 바뀐 여덟 행(#118 #587 #593 #594 #595 #602 #606 #607)만 고쳤다. ‘부분’은 일부 작업만 진행할 수 있다는 뜻이다.
2026-12-24에 조회한 열린 이슈도 18건이다. s18에서 닫은 이슈는 없다.
s18 2~4단계의 변경은 v0.19.6으로 2026-12-24에 운영에 배포했다. ‘남은 수용 항목’ 열은 s17대로 두고 진행은 ‘에이전트 가능 범위’ 열에 적었다. ‘남은 수용 항목’에서 뺀 것은 미채택으로 확정된 미러 자동 수집(#118, #606)뿐이다.

| 이슈 | 남은 수용 항목 | 에이전트 가능 범위 | 사용자 조치 | 근거 |
|---|---|---|---|---|
| [#1](https://github.com/object-so/swiftregistry-io/issues/1) 로드맵 | 본문 미체크 12개: P2·P3·P4 완료, 전체 수용 기준 대조, 마일스톤·보안 경고·미릴리스 정합, 자원·브랜치 회수, 외부 권한, 최종 감사, 실제 조직 미러 진단, 실제 조직·인증·결제 이관 | 부분. 수용표 갱신, Dependabot PR 처리, 브랜치 판정은 가능하다. 종료는 하위 이슈에 종속된다 | 하위 이슈별 외부 조치. s18 운영 배포는 자율 결정한다 | [7598809529](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7598809529), [v0.19.4](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7812063574) |
| [#118](https://github.com/object-so/swiftregistry-io/issues/118) Phase 14 | 승인된 Enterprise 게이트웨이의 실제 CONNECT/TLS·차단 관측, 운영 백업·복구, #124. 미러 자동 수집 경로는 2026-12-23에 채택하지 않기로 확정해 남은 항목에서 뺐다 | 불가. 격리 시험은 끝났고 실제 게이트웨이가 필요하다. 미러 자동 수집은 구현하지 않는다. 수동 CLI 미러가 정식 경로다 | 승인된 Enterprise 게이트웨이와 환경 | [7524217398](https://github.com/object-so/swiftregistry-io/issues/118#issuecomment-7524217398) |
| [#124](https://github.com/object-so/swiftregistry-io/issues/124) 보안 체크리스트 | 운영 RPO/RTO(분리 복구에서 DB·원본 MinIO·환경 키 개정판·서비스 복귀 대조), 원본 MinIO 정책·ACL, Enterprise 게이트웨이 | 부분. 배포 뒤 첫 정기 백업 성공 여부는 기존 읽기 자격이 있으면 재조회할 수 있다(12-10 시점 미확인). 나머지는 외부 조치가 필요하다 | 분리 복구 환경과 실행 승인, RPO/RTO 값, 원본 MinIO 읽기 전용 관리자 역할, 게이트웨이 | [7599899997](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7599899997), [백업 미확인](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7598991313) |
| [#580](https://github.com/object-so/swiftregistry-io/issues/580) P2 | 하위 #585·#587, 공통 계약 체크박스 | 불가. 본문에 근거를 연결하는 일만 남았고 종료는 하위 이슈에 종속된다 | 호스트 전환과 과금 전환 결정 | [7506656490](https://github.com/object-so/swiftregistry-io/issues/580#issuecomment-7506656490) |
| [#585](https://github.com/object-so/swiftregistry-io/issues/585) 조직 결제 | 운영 계량 활성화(API·워커·Caddy 모두 `REGISTRY_TRANSFER_CAPTURE=false`), 영속 스풀 검증, 과금 전환, Toss 시험 상점 대사. 본문의 조직 바인딩·귀속 불변·회귀 체크박스도 미체크다 | 불가. 격리 시험은 끝났고 운영 설정과 결제 자격이 필요하다 | 계량 활성화와 전환 시각 승인, Toss 시험 상점 키 | [7598701378](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7598701378) |
| [#587](https://github.com/object-so/swiftregistry-io/issues/587) 호스트 전환 | 호스트×인증×조직×역할 조합표, 고위험 조합 fixture, 장애 시나리오, 필수 gate, console·admin DNS(NXDOMAIN)와 TLS, 로그인 후 역할·교차 조직, 운영 rollback | 부분. registry 호스트의 관리 API 차단 목록 수정(`7f880b4`)은 v0.19.6으로 배포했다. 2026-12-23에 조합표의 시험 공백 N3·N5·N9를 시험 6개로 채웠다(`8db5c54`). 로그인 후 조직 수·역할별 화면(N4)과 운영 전환은 남았다 | DNS·호스트 전환 승인, #627 저장소 승인, 시험 계정 | [7598785492](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7598785492), [DNS](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7506859420), [8db5c54](https://github.com/object-so/swiftregistry-io/commit/8db5c54) |
| [#588](https://github.com/object-so/swiftregistry-io/issues/588) P3 | 하위 #589 #590 #593 #594 #595 | 불가. 근거 연결만 가능하다 | 하위 이슈의 조치 | [7506679441](https://github.com/object-so/swiftregistry-io/issues/588#issuecomment-7506679441) |
| [#589](https://github.com/object-so/swiftregistry-io/issues/589) 소셜 로그인 | 실제 GitHub·Google 시험 앱, callback, client ID, 동의 화면, 실계정 로그인. 운영 공급자는 0개다 | 불가. 외부 앱 등록이 필요하다 | 두 공급자의 시험 앱 등록과 콜백 승인, 허용 사용자, 비밀 파일 참조 연결 | [7598754055](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-7598754055) |
| [#590](https://github.com/object-so/swiftregistry-io/issues/590) 계정 연결 | 실제 제공자에서 연결·해제·동의 철회 | 불가. 격리 경합·롤백 검증은 끝났고 #589에 종속된다 | #589와 같다 | [7503896021](https://github.com/object-so/swiftregistry-io/issues/590#issuecomment-7503896021) |
| [#593](https://github.com/object-so/swiftregistry-io/issues/593) 운영자 역할 | 역할×동작 표 확정, 세부 예외, 운영 전용 호스트·담당자 정책, 역할 변경·퇴사·자격 회전, 정기 검토, 회수 실패 경보 | 부분. 역할×동작 표는 동작 키 12개×역할 6개가 됐다(종결 동작 추가, `926a91d`). 2026-12-23에 감사·릴리스·신뢰 발행·공급망 조회의 역할별 403과 완료 경로의 역할 부족 거부를 시험으로 고정했다(`8db5c54`). 정책 확정과 운영 검증은 불가 | 검토 주기·담당자·경보 경로 결정, 운영자 호스트 승인 | [7505268357](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7505268357), [8db5c54](https://github.com/object-so/swiftregistry-io/commit/8db5c54) |
| [#594](https://github.com/object-so/swiftregistry-io/issues/594) 운영자 콘솔 | 10개 메뉴 예시 화면, 미구현 버튼 비활성, 전용 호스트 검증, 메뉴별 API 분류, 감사 보존·폐기 정책, 민감 작업 결과 상태. 구현된 메뉴는 5개다 | 부분. 12-19에 기록한 코드 결함 4건(C1~C4)은 2026-12-23에 고쳤다(`7ab85a8`, `926a91d`, `8631b8a`, v0.19.6 배포). 거부된 민감 작업은 화면이 사유를 보여 준다. 문서 불일치 9건의 처리 상태는 이번에 다시 대조하지 않아 미확인이다. 실제 운영 콘솔은 불가 | 감사 보존 기간, 미확정 메뉴 범위, 운영자 계정과 호스트 | [7506312439](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439), [12-19 결함 기록](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7861976257) |
| [#595](https://github.com/object-so/swiftregistry-io/issues/595) 민감 작업 | 격리·해제의 ZIP 본문 전송과 캐시 무효화, 사유의 개인정보 최소화, 외부 결제 성공 뒤 DB·감사 실패의 실대사, 잠금 경합과 결제 제출 대기 중 세션 변경의 재인가, rollback 3단계, 결과 화면, 권한 검토·회수 경보, 감사 보존 | 부분. 코드로 가능한 거부·재인가 시험은 12-18에 보강했다(11종×8사유). 2026-12-23에 결함 C1~C4를 고쳤다(`7ab85a8`, `926a91d`, `8631b8a`, v0.19.6 배포). 미재현 3건은 시험으로 고정했다(`8db5c54`): 계정 행 잠금 경합, 결제 제출을 기다리는 도중의 세션 변경, 격리 릴리스의 읽기 12요청. 결제 조회·대사의 HTTP 경로 시험도 넣었다. 동작별 대상 행의 잠금 경합, 실제 캐시 무효화, Toss 실대사, 정책은 남았다 | Toss 시험 상점, 감사 보존·폐기 기간, 담당자 | [7521286179](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7521286179), [7506105230](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7506105230), [12-18 시험](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7824935734), [12-19 결함 기록](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7861976528), [877dd9d](https://github.com/object-so/swiftregistry-io/commit/877dd9d) |
| [#596](https://github.com/object-so/swiftregistry-io/issues/596) P4 | 하위 #602 #605 #606 #607. #598·#600은 12-17에 닫혔다. 본문의 #600 줄은 12-19에 체크했고, #598 줄은 공통 계약 3줄의 근거가 없어 체크하지 않았다 | 부분. 근거가 모든 절을 덮는 줄만 체크할 수 있다 | 하위 이슈의 조치 | [7506444888](https://github.com/object-so/swiftregistry-io/issues/596#issuecomment-7506444888) |
| [#602](https://github.com/object-so/swiftregistry-io/issues/602) 공급망 | 운영 스캐너 적용, 실제 공급망 경보 수신과 운영자 응답. 본문 미체크 1개 | 부분. MinIO 검증은 버전 하한(`f883690`), Go 의존성 HIGH 10건 해소(`134d08c`), producer 고정값 갱신(`891ca95`)으로 복구했고 `23c27ff`에서 통과했다([main 50214499731](https://github.com/object-so/swiftregistry-io/actions/runs/50214499731)). 운영 MinIO 이미지는 백업을 확인한 뒤 바꾸고 v0.19.7로 따로 배포하기로 2026-12-23에 정했다. 게시 workflow를 main에서 실행해 성공했다([51310172227](https://github.com/object-so/swiftregistry-io/actions/runs/51310172227)). 이미지 비교와 pin 변경은 GHCR 읽기 권한 뒤에 한다 | 운영 정책 활성화 승인, 알림 수신자와 메일 제공자 설정, GHCR `read:packages` 권한 | [7595906443](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7595906443), [MinIO 정정](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7812063574) |
| [#605](https://github.com/object-so/swiftregistry-io/issues/605) CLI·스킬 | GHCR 이미지 pull 뒤 CLI 실행(익명 401, 현재 자격 403), 실제 JFrog 연동, 공통 체크박스 3개 | 부분. 12-18에 스킬 주장 149개를 대조해 불일치를 고쳤다. GHCR와 JFrog는 외부 권한이 필요하다 | GHCR `read:packages` 권한 또는 패키지 공개, JFrog 시험 인스턴스 | [7598916525](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7598916525), [7598896864](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7598896864), [12-18 대조](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7825481617) |
| [#606](https://github.com/object-so/swiftregistry-io/issues/606) 운영 검증 | 기능별 증거 분리, quota·SLO·경보 임계값, 복원과 RPO/RTO, 성능 목표, 증거 유효 조건과 런북. 미러 자동 수집은 2026-12-23에 채택하지 않기로 확정해 남은 항목에서 뺐다 | 부분. 워커 설정 전달은 v0.19.4에 배포하고 확인했다. 미러 자동 수집 서버 기능은 만들지 않는다. 수동 CLI 미러가 정식 경로다. 이슈에 이 결정을 기록하는 일은 7단계에 남았다 | SLO·RPO/RTO 정책, 운영 조직 로그인과 미러 프로필 승인, 시험 수신처 | [7599626336](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7599626336), [워커](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7598965864), [미등록 작업](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7506757834) |
| [#607](https://github.com/object-so/swiftregistry-io/issues/607) 화면·최종 대조 | 운영자 4화면과 보호 화면, 값이 채워지지 않은 7개 화면, 1280 폭, 모션, 상호작용 상태, 최종 종료 대조, #126~#131 미체크 항목 대조 | 부분. 12-18에 828건을 캡처했고 유효 768건(64화면)에서 레이아웃 결함은 0건이다. 2026-12-23에 1280 폭, 모션 감소, 상호작용 상태를 33화면×3언어×2테마로 캡처했다. 넘침과 잘림은 0건이다. 운영자 화면 12장은 개발 서버와 모의 API로 찍었다. 대화상자 위치 결함 1건을 찾아 고쳤고(`e984ad7`) 웹 관찰 11건 가운데 8건을 고쳤다(`870428c`). 둘 다 v0.19.6으로 배포했다 | 운영 로그인 세션과 운영자 권한 | [7540371501](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7540371501), [관계 감사](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7519018648), [12-18 캡처](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7825482223), [007f3bb](https://github.com/object-so/swiftregistry-io/commit/007f3bb) |
| [#627](https://github.com/object-so/swiftregistry-io/issues/627) 환경 버전 보관 | 저장소 승인(역할·암호화·키·보존), 승인된 방식에서 이전 버전 조회·거부 재현과 체크포인트 대조 | 불가. 저장소 선택이 선행 조건이다. 기존 백업 버킷에는 Object Lock이 없다 | 저장소, 읽기·쓰기·삭제 역할, 키, 보존 기간 승인 | [7598824712](https://github.com/object-so/swiftregistry-io/issues/627#issuecomment-7598824712), [버킷 조건](https://github.com/object-so/swiftregistry-io/issues/627#issuecomment-7506615136) |

닫힘: #598([근거](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7799633498)), #600([근거](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7799634868)). 운영 다음 페이지를 실증하고 2026-12-17에 닫았다. #598 본문의 공통 계약 3줄은 미체크로 남아 있어 닫힘 판정의 재확인이 필요하다.

## 외부 대기 재개 조건

s17 표에서 두 줄이 바뀌었다. 미러 자동 수집 채택 결정은 '채택하지 않음'으로 끝나 뺐다. MinIO 줄은 결정이 끝나 권한 대기로 바꿨다.

| 재개 조건 | 관련 이슈 | 재개할 작업 |
|---|---|---|
| Toss 시험 상점 키, 계량 활성화와 과금 전환 시각 | #585 #595 #580 | 스풀 검증·결제 대사 후 승인 시각에 전환한다 |
| GitHub·Google 시험 앱 등록 | #589 #590 | 실계정 로그인·연결·해제·동의 철회를 시험한다 |
| console·admin DNS 전환 승인, 운영자 계정 | #587 #593 #594 #607 | TLS·역할·교차 조직과 보호 화면을 확인한다 |
| 환경 파일 저장소와 분리 복구 환경, RPO/RTO 값 | #627 #124 #606 #587 | 이전 환경 조회·거부와 분리 복구 시간을 검증한다 |
| 감사 보존·폐기 기간, 권한 검토 주기와 담당자 | #593 #594 #595 | 권한 회수·경보와 감사 폐기를 검증한다 |
| Enterprise 게이트웨이, 원본 MinIO 읽기 전용 관리자 역할 | #118 #124 | CONNECT·TLS·차단과 버킷 정책을 확인한다 |
| GHCR 읽기 권한, JFrog 시험 인스턴스, 경보 수신처와 메일 제공자, 운영 정책 활성화 승인 | #605 #602 #606 | CLI 실행·연동·경보 수신을 각각 검증한다 |
| GHCR `read:packages` 권한(사용자 조치) | #602 | 운영 이미지와 새 이미지를 비교하고 pin을 바꾼다. 최신 백업과 되돌리기 절차를 확인한 뒤 배포한다 |

## 원격 브랜치 판정

12월 27일 조회에서는 원격에 main과 develop만 있었다. 아래는 2026-12-24 기준이며 당시 main과 develop은 v0.19.6의 `785a75a`에서 같았다.

- v0.19.6 승급으로 main에 들어간 브랜치 5개다. `fix/587-registry-management-prefixes` 7f880b4, `fix/595-operator-action-outcomes` 8631b8a, `test/587-595-authorization-gaps` 8db5c54, `fix/607-web-observations` e984ad7, `docs/s17-closeout-final` d8d9677이다. 7단계에서 SHA를 기록하고 지운다.
- `feature/125-enterprise-image-access` 5139690은 develop에 들어가지 않았다. s17의 판정대로 [일회성 검증](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7481970890)으로 남긴다.
- Dependabot 브랜치 2개가 남았다. `swift-nio-http2-1.46.1` 66e8d9b와 `types/node-26.6.12` 3c58a01이다. 두 브랜치의 PR(#628, #637)은 이미 닫혔다. 1.46.1은 받지 않는다. 보안 권고 GHSA-q3g2-m552-3r9c의 수정 버전 1.45.0이 이미 고정돼 있어 대체가 확인됐으므로 SHA를 기록하고 지운다. `@types/node` 26은 MCP가 지원하는 Node 하한 20과 맞지 않아 받지 않기로 했고, 브랜치는 남긴다.
- s18에서 지운 브랜치는 없다.

## 로컬 도구 버전

2026-12-23에 각 도구의 버전 명령으로 확인했다. CI·런타임의 `swift:6.1` digest, Node 24, pnpm 9.15.4 고정값은 바꾸지 않는다. 로컬 pnpm은 CI 고정값과 다르다. 로컬 Node 26에서는 웹 단위 시험 31건이 실패해 웹 시험은 Node 24.14.1로 실행했다.

| 도구 | 버전 |
|---|---|
| Claude Code | 2.1.357 |
| codex-cli | 0.179.0 |
| gh | 2.108.0 |
| Docker | 29.10.2 |
| Node | 26.13.1 |
| pnpm | 11.5.1 |
| Swift | 6.4.4 |
| swiftformat | 0.64.8 |
| graphify | 0.9.132 |
| codegraph | 1.6.7 |
| hc(Herdr Core) | 0.1.23 |
| herdr | 0.9.5 |
| Python | 3.14.5 |
