# s17 운영 수용 정비와 v0.19.4 배포 계획

[로드맵 #1](https://github.com/object-so/swiftregistry-io/issues/1)의 남은 수용 항목을 v0.19.3 배포 이후 근거와 대조한다.
에이전트가 처리할 항목을 끝내고 v0.19.4를 배포한다. 외부 조치가 필요한 항목은 재개 조건과 함께 열린 상태로 둔다.

## 2026-12-17 사용자 결정

- [s15](../s15-release-catchup/plan.md)를 이 계획으로 대체한다. 정비·에이전트가 수행할 수 있는 수용 작업과 운영 배포를 자율 진행한다. s17은 goal을 등록하지 않는다.
- Codex gpt-6.3-astra/medium은 구현, Claude Opus는 오케스트레이션·검증·git, Claude Fable은 문서·대조를 맡는다.
- 운영 공개 예제 패키지 6건을 추가 게시해 #598·#600의 다음 페이지를 검증한다. 게시 결정과 검증 결과는 구분한다.
- 미커밋 변경은 `.agent/reconcile-20261217`에 보관한 뒤 정리했다. 누락된 네 커밋의 내용을 [develop 6aadb73](https://github.com/object-so/swiftregistry-io/commit/6aadb73)에 재적용했다.

## 실행 순서

- [x] 0 기준선 정리. 미커밋 사본을 보존하고 develop 재적용 결과와 작업 브랜치 기준을 대조했다.
- [x] 1 기록 종합. Codex·Claude 작업 기록과 GitHub 근거를 아래 수용표와 브랜치 판정에 반영했다.
- [x] 2 지침 최신화. [실행 런북](../../AGENTS.md), [Claude 지침](../../CLAUDE.md), [D25](../../intent/org-transfer-and-backlog/spec.md)와 운영 문서를 맞췄다.
- [x] 3 Dependabot. #629·#631·#632·#634·#636을 병합하고 #637은 #543·#621과 같은 이유로 닫았다(2026-12-17). #636은 "검증 job 없음" 게이트 실패를 SHA·`action.yml` 대조로 검토했다. #633·#635는 재기반 뒤 ci-success를 확인하고 2026-12-18에 병합했다.
- [x] 4 에이전트 가능 수용 작업. 공개 예제 6건을 게시해 #598·#600의 운영 다음 페이지를 실증하고 두 이슈를 닫았다. #606은 워커의 웹훅·메일 설정 전달을 고쳤다(운영 조직 웹훅 0개 확인). 미러 자동 수집 서버 기능은 SSRF 표면을 늘리는 제품 결정이라 사용자 결정으로 남겼다. 2026-12-18: #595 거부·재인가 시험을 보강했다(제품 코드 변경 없음, Linux 일회용 DB 157건 실패 0, [기록](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7824935734)). #605는 스킬 주장 149개를 대조해 불일치 8개와 CLI 도움말 1건을 고쳤다([기록](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7825481617)). #607은 828개 조합을 캡처했고 레이아웃 결함은 0건이었다([기록](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7825482223)). MinIO 검증은 고정 producer, Alpine 리비전 하한, Go 의존성 HIGH 10건을 고쳐 다시 통과시켰다(#602).
- [x] 5 v0.19.4 승급·배포(2026-12-18). develop CI 50030224220 → main ff `27bf672` → main CI 50054875072 → 서명 태그·release 50077196703 → lilith 컨트롤러 배포, 스모크 26/0, healthz 0.19.4. 4346344에서 검출된 CVE-2026-150246은 런타임 shadow 도구 제거로 해소했다([기록](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7812063574)).
- [ ] 6 정합·종료. #1·#607과 마일스톤, 열린 이슈·PR, 보안 경고, 미릴리스 변경, 브랜치·자원 회수를 대조한다. 수용 근거가 갖춰진 항목만 닫는다.

## 열린 이슈 20건

2026-12-17 06:49~06:54 UTC GitHub 조사에 당일 결정과 `6aadb73`을 반영했다. ‘부분’은 일부 작업만 진행할 수 있다는 뜻이다.
#606의 웹훅·메일 작업 미등록 기록은 v0.19.1 기준이다. v0.19.3에서 다시 확인한다.

| 이슈 | 남은 수용 항목 | 에이전트 가능 범위 | 사용자 조치 | 근거 |
|---|---|---|---|---|
| [#1](https://github.com/object-so/swiftregistry-io/issues/1) 로드맵 | 본문 미체크 13개: P2·P3·P4 완료, 전체 수용 기준 대조, 마일스톤·보안 경고·미릴리스 정합, 자원·브랜치 회수, 외부 권한, 최종 감사, 실제 조직 미러 진단, 실제 조직·인증·결제 이관 | 부분. 수용표 갱신, Dependabot PR 처리, 브랜치 판정은 가능하다. 종료는 하위 이슈에 종속된다 | 하위 이슈별 외부 조치. s17 운영 배포는 자율 결정한다 | [7598809529](https://github.com/object-so/swiftregistry-io/issues/1#issuecomment-7598809529) |
| [#118](https://github.com/object-so/swiftregistry-io/issues/118) Phase 14 | 승인된 Enterprise 게이트웨이의 실제 CONNECT/TLS·차단 관측, 미러 자동 수집 경로, 운영 백업·복구, #124 | 불가. 격리 시험은 끝났고 실제 게이트웨이가 필요하다. 미러 수집 구현은 #606에서 다룬다 | 승인된 Enterprise 게이트웨이와 환경 | [7524217398](https://github.com/object-so/swiftregistry-io/issues/118#issuecomment-7524217398) |
| [#124](https://github.com/object-so/swiftregistry-io/issues/124) 보안 체크리스트 | 운영 RPO/RTO(분리 복구에서 DB·원본 MinIO·환경 키 개정판·서비스 복귀 대조), 원본 MinIO 정책·ACL, Enterprise 게이트웨이 | 부분. 배포 뒤 첫 정기 백업 성공 여부는 기존 읽기 자격이 있으면 재조회할 수 있다(12-10 시점 미확인). 나머지는 외부 조치가 필요하다 | 분리 복구 환경과 실행 승인, RPO/RTO 값, 원본 MinIO 읽기 전용 관리자 역할, 게이트웨이 | [7599899997](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7599899997), [백업 미확인](https://github.com/object-so/swiftregistry-io/issues/124#issuecomment-7598991313) |
| [#580](https://github.com/object-so/swiftregistry-io/issues/580) P2 | 하위 #585·#587, 공통 계약 체크박스 | 불가. 본문에 근거를 연결하는 일만 남았고 종료는 하위 이슈에 종속된다 | 호스트 전환과 과금 전환 결정 | [7506656490](https://github.com/object-so/swiftregistry-io/issues/580#issuecomment-7506656490) |
| [#585](https://github.com/object-so/swiftregistry-io/issues/585) 조직 결제 | 운영 계량 활성화(API·워커·Caddy 모두 `REGISTRY_TRANSFER_CAPTURE=false`), 영속 스풀 검증, 과금 전환, Toss 시험 상점 대사. 본문의 조직 바인딩·귀속 불변·회귀 체크박스도 미체크다 | 불가. 격리 시험은 끝났고 운영 설정과 결제 자격이 필요하다 | 계량 활성화와 전환 시각 승인, Toss 시험 상점 키 | [7598701378](https://github.com/object-so/swiftregistry-io/issues/585#issuecomment-7598701378) |
| [#587](https://github.com/object-so/swiftregistry-io/issues/587) 호스트 전환 | 호스트×인증×조직×역할 조합표, 고위험 조합 fixture, 장애 시나리오, 필수 gate, console·admin DNS(NXDOMAIN)와 TLS, 로그인 후 역할·교차 조직, 운영 rollback | 부분. 조합표와 문서는 가능하다. 운영 전환은 불가 | DNS·호스트 전환 승인, #627 저장소 승인, 시험 계정 | [7598785492](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7598785492), [DNS](https://github.com/object-so/swiftregistry-io/issues/587#issuecomment-7506859420) |
| [#588](https://github.com/object-so/swiftregistry-io/issues/588) P3 | 하위 #589 #590 #593 #594 #595 | 불가. 근거 연결만 가능하다 | 하위 이슈의 조치 | [7506679441](https://github.com/object-so/swiftregistry-io/issues/588#issuecomment-7506679441) |
| [#589](https://github.com/object-so/swiftregistry-io/issues/589) 소셜 로그인 | 실제 GitHub·Google 시험 앱, callback, client ID, 동의 화면, 실계정 로그인. 운영 공급자는 0개다 | 불가. 외부 앱 등록이 필요하다 | 두 공급자의 시험 앱 등록과 콜백 승인, 허용 사용자, 비밀 파일 참조 연결 | [7598754055](https://github.com/object-so/swiftregistry-io/issues/589#issuecomment-7598754055) |
| [#590](https://github.com/object-so/swiftregistry-io/issues/590) 계정 연결 | 실제 제공자에서 연결·해제·동의 철회 | 불가. 격리 경합·롤백 검증은 끝났고 #589에 종속된다 | #589와 같다 | [7503896021](https://github.com/object-so/swiftregistry-io/issues/590#issuecomment-7503896021) |
| [#593](https://github.com/object-so/swiftregistry-io/issues/593) 운영자 역할 | 역할×동작 표 확정, 세부 예외, 운영 전용 호스트·담당자 정책, 역할 변경·퇴사·자격 회전, 정기 검토, 회수 실패 경보 | 부분. 표와 런북 초안은 가능하다. 정책 확정과 운영 검증은 불가 | 검토 주기·담당자·경보 경로 결정, 운영자 호스트 승인 | [7505268357](https://github.com/object-so/swiftregistry-io/issues/593#issuecomment-7505268357) |
| [#594](https://github.com/object-so/swiftregistry-io/issues/594) 운영자 콘솔 | 10개 메뉴 예시 화면, 미구현 버튼 비활성, 전용 호스트 검증, 메뉴별 API 분류, 감사 보존·폐기 정책, 민감 작업 결과 상태. 구현된 메뉴는 5개다 | 부분. 분류표와 합성 데이터 검증은 가능하다. 실제 운영 콘솔은 불가 | 감사 보존 기간, 미확정 메뉴 범위, 운영자 계정과 호스트 | [7506312439](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7506312439) |
| [#595](https://github.com/object-so/swiftregistry-io/issues/595) 민감 작업 | 격리·해제 효과와 스모크, 사유의 개인정보 최소화, 외부 결제 성공 뒤 DB·감사 실패 처리, 거부 시험 전수, 예약·수락 작업의 재인가 기준, 결과 화면, 권한 검토·회수 경보, 감사 보존 | 부분. 재인가 시험, 거부 시험 보강, 격리 효과 문서화는 코드로 가능하다. Toss 실대사와 정책은 불가 | Toss 시험 상점, 감사 보존·폐기 기간, 담당자 | [7521286179](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7521286179), [7506105230](https://github.com/object-so/swiftregistry-io/issues/595#issuecomment-7506105230) |
| [#596](https://github.com/object-so/swiftregistry-io/issues/596) P4 | 하위 #598 #600 #602 #605 #606 #607 | 불가. 근거 연결만 가능하다 | 하위 이슈의 조치 | [7506444888](https://github.com/object-so/swiftregistry-io/issues/596#issuecomment-7506444888) |
| [#598](https://github.com/object-so/swiftregistry-io/issues/598) Registry 표준 | 운영에서 결과가 있는 다음 페이지의 `Link` 헤더, 공통 체크박스 3개. HEAD·206·416·400은 확인했다 | 가능. 예제 게시 후 `limit=1`로 다음 링크를 따라가 결과를 확인한다 | 6건 추가 게시 결정 완료 | [7598663431](https://github.com/object-so/swiftregistry-io/issues/598#issuecomment-7598663431) |
| [#600](https://github.com/object-so/swiftregistry-io/issues/600) 카탈로그 | 운영 웹의 다음 페이지. 오류 안내 3언어는 확인했다 | 가능. 총 7건으로 첫 화면 6건과 다음 페이지를 확인한다 | 6건 추가 게시 결정 완료 | [7599028783](https://github.com/object-so/swiftregistry-io/issues/600#issuecomment-7599028783) |
| [#602](https://github.com/object-so/swiftregistry-io/issues/602) 공급망 | 운영 스캐너 적용, 실제 공급망 경보 수신과 운영자 응답. 본문 미체크 1개 | 부분. `2c2c083`은 재적용했다. 대상 CI와 배포 후 동작을 확인한다 | 운영 정책 활성화 승인, 알림 수신자와 메일 제공자 설정 | [7595906443](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7595906443) |
| [#605](https://github.com/object-so/swiftregistry-io/issues/605) CLI·스킬 | GHCR 이미지 pull 뒤 CLI 실행(익명 401, 현재 자격 403), 실제 JFrog 연동, 공통 체크박스 3개 | 불가. 두 항목 모두 외부 권한이 필요하다 | GHCR `read:packages` 권한 또는 패키지 공개, JFrog 시험 인스턴스 | [7598916525](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7598916525), [7598896864](https://github.com/object-so/swiftregistry-io/issues/605#issuecomment-7598896864) |
| [#606](https://github.com/object-so/swiftregistry-io/issues/606) 운영 검증 | 기능별 증거 분리, quota·SLO·경보 임계값, 미러 자동 수집(워커에 가져오기 작업이 없음), 복원과 RPO/RTO, 성능 목표, 증거 유효 조건과 런북 | 부분. 미러 수집 구현·격리 시험과 워커 설정 전달 확인이 가능하다. 재검증 조건은 재적용했다 | SLO·RPO/RTO 정책, 운영 조직 로그인과 미러 프로필 승인, 시험 수신처 | [7599626336](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7599626336), [워커](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7598965864), [미등록 작업](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7506757834) |
| [#607](https://github.com/object-so/swiftregistry-io/issues/607) 화면·최종 대조 | 전체 화면·상태×3언어×2테마×해상도×모션 비교, 보호 화면과 운영 콘솔, 최종 종료 대조, #126~#131 미체크 항목 대조 | 부분. 로컬 mock 화면 대조와 수용표 갱신은 가능하다. 보호된 운영 화면은 불가 | 운영 로그인 세션과 운영자 권한 | [7540371501](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7540371501), [관계 감사](https://github.com/object-so/swiftregistry-io/issues/607#issuecomment-7519018648) |
| [#627](https://github.com/object-so/swiftregistry-io/issues/627) 환경 버전 보관 | 저장소 승인(역할·암호화·키·보존), 승인된 방식에서 이전 버전 조회·거부 재현과 체크포인트 대조 | 불가. 저장소 선택이 선행 조건이다. 기존 백업 버킷에는 Object Lock이 없다 | 저장소, 읽기·쓰기·삭제 역할, 키, 보존 기간 승인 | [7598824712](https://github.com/object-so/swiftregistry-io/issues/627#issuecomment-7598824712), [버킷 조건](https://github.com/object-so/swiftregistry-io/issues/627#issuecomment-7506615136) |

## 외부 대기 재개 조건

| 재개 조건 | 관련 이슈 | 재개할 작업 |
|---|---|---|
| 공개 예제 6건 추가 게시 승인 완료 | #598 #600 | 대기 해제. 6건을 게시하고 API·웹을 검증한다 |
| Toss 시험 상점 키, 계량 활성화와 과금 전환 시각 | #585 #595 #580 | 스풀 검증·결제 대사 후 승인 시각에 전환한다 |
| GitHub·Google 시험 앱 등록 | #589 #590 | 실계정 로그인·연결·해제·동의 철회를 시험한다 |
| console·admin DNS 전환 승인, 운영자 계정 | #587 #593 #594 #607 | TLS·역할·교차 조직과 보호 화면을 확인한다 |
| 환경 파일 저장소와 분리 복구 환경, RPO/RTO 값 | #627 #124 #606 #587 | 이전 환경 조회·거부와 분리 복구 시간을 검증한다 |
| 감사 보존·폐기 기간, 권한 검토 주기와 담당자 | #593 #594 #595 | 권한 회수·경보와 감사 폐기를 검증한다 |
| Enterprise 게이트웨이, 원본 MinIO 읽기 전용 관리자 역할 | #118 #124 | CONNECT·TLS·차단과 버킷 정책을 확인한다 |
| GHCR 읽기 권한, JFrog 시험 인스턴스, 경보 수신처와 메일 제공자 | #605 #602 #606 | CLI 실행·연동·경보 수신을 각각 검증한다 |

## 원격 브랜치 판정

조사 당시 `109493f` 기준 미병합 45개는 feature 36개와 Dependabot 9개다. 이후 기준이 바뀌었으므로 삭제 전에 다시 비교한다.

- feature 11개는 대체를 확인했다. 나머지 25개의 고유 커밋 7개 중 [공개 저장소 검증 9189b6c](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7452724172), [MinIO 시작 2c2c083](https://github.com/object-so/swiftregistry-io/issues/602#issuecomment-7454209167), [근거 재검증 조건 928552b·ce57ec7](https://github.com/object-so/swiftregistry-io/issues/606#issuecomment-7457566777)은 재적용했다.
- 누적 브랜치 22개는 공통 변경을 제외하고 다시 대조한다. `1617184`의 대기 job 안내는 별도 판단한다. `41d6bce`·`5139690`은 [일회성 검증](https://github.com/object-so/swiftregistry-io/issues/125#issuecomment-7481970890)으로 남긴다. 삭제 전 브랜치·SHA·대체 근거를 기록한다.
- Dependabot 8개는 열린 PR에 연결됐다. [#628](https://github.com/object-so/swiftregistry-io/pull/628#issuecomment-7482902323)은 보안 수정 1.45.0 반영 뒤 미병합 종료했다. `66e8d9b`의 1.46.1 갱신은 별도로 판정한다.

## 로컬 도구 버전

2026-12-17 기준이다. CI·런타임의 `swift:6.1` digest, Node 24, pnpm 9.15.4 고정값은 바꾸지 않는다.

| 도구 | 버전 |
|---|---|
| Swift | 6.4.4 |
| codex-cli | 0.178.0 |
| Claude Code | 2.1.351 |
| hc(Herdr Core) | 0.1.23 |
| herdr | 0.9.5 |
| gh | 2.108.0 |
| Docker | 29.10.2 |
| Node | 26.13.1 |
| Python | 3.14.5 |
| swiftformat | 0.64.8 |
| graphify | 0.9.130 |
| codegraph | 1.6.7 |
