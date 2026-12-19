# 운영자 콘솔 화면 계약

운영자 콘솔은 언어별 `/{locale}/operator` 한 화면에서 개요, 감사 로그, 결제, 릴리스 격리, 운영자 정책의 다섯 섹션을 제공한다. 섹션은 `#operator-overview`, `#operator-audit`, `#operator-payment`, `#operator-quarantine`, `#operator-policy` 해시로 구분한다. 기존 호스트 제한과 별도 운영자 세션은 [운영자 인증](operator-authentication.md)을 따른다. 화면의 작업 버튼은 [운영자 인가](operator-authorization.md)의 서버 동작 키가 있을 때 제공한다. 아래 표의 행은 [#594](https://github.com/object-so/swiftregistry-io/issues/594) 본문이 나열한 메뉴 10개(overview, org, users, packages, jobs, security, billing, incidents, audit, operator policy)와 묶는 방식이 다르다. 이 표는 조직과 사용자를 한 행으로 묶고 최초 설정·비상 복구를 넣는다. 메뉴별 구현 여부와 API 분류는 [역할·동작 표와 메뉴별 API 분류](operator-role-action-menu-api.md)의 3절에 있다.

| 화면 | 현재 연결 | 목록·상세 구현의 조건 |
| --- | --- | --- |
| 개요 | `operatorMe`, `#operator-overview` | 본인 계정과 활성 역할만 표시. 운영 집계에는 별도 조회 계약 필요 |
| 조직·사용자 | 승인 시안의 `orgDetail`, `userDetail` | 운영자 전용 검색·대상 범위·최소 응답 필드 확정 |
| 패키지·릴리스 | `#operator-quarantine`, `lookupOperatorRelease`, `completeOperatorAction`의 `quarantineRelease`·`restoreRelease`. 목록·상세는 승인 시안의 `pkgDetail` | 보안 담당자·최고운영자가 scope·name·version으로 릴리스 한 건을 조회해 격리·복원. 목록·필터·일반 상세는 조회 범위와 릴리스 가시성 확인 뒤 연결. 격리·해제는 [#595](https://github.com/object-so/swiftregistry-io/issues/595)와 연계 |
| 가져오기·미러·작업 | 승인 시안의 `jobDetail` | 작업 상태·재시도·회수 후 재인가를 [#606](https://github.com/object-so/swiftregistry-io/issues/606)과 연계 |
| 보안 사건 | 승인 시안의 `incidentDetail` | 사건 목록·상세의 역할과 대상 범위, 변경 감사 확정 |
| 구독·결제 | `#operator-payment`, `lookupOperatorPayment`, `reconcileOperatorPayment`, `completeOperatorAction`의 `cancelPayment`. 주문 목록은 승인 시안의 `orderDetail` | 최고운영자가 결제 시도 ID로 한 건을 조회·취소·대사. 주문 목록은 운영자용 조회 권한과 필드 확정 뒤 연결. 환불 상태는 결제사 대조 결과 사용 |
| 상태·공지 | 공개 상태 조회 | 운영자 쓰기의 권한과 변경 기록을 별도 검증 |
| 감사 로그 | #595의 `listOperatorAudit`, `completeOperatorAction`의 `exportAudit` | 최고운영자·감사 담당자는 조회. 최고운영자만 사유를 입력하고 UV 패스키로 확인한 뒤 내보내기. 조회와 내보내기도 감사 |
| 운영자 정책 | `#operator-policy`, `operatorActionOptions`, `completeOperatorAction` | 서버가 허용한 초대·취소·역할 부여·회수. 대상과 사유를 바인딩한 UV 패스키 확인 |
| 최초 설정·비상 복구 | `/{locale}/operator-recovery` | 최초 설정과 전원 잠금 복구는 [로컬 운영 절차](operator-bootstrap-contract.md)에 따른다 |

로그인 확인 중에는 계정별 내용을 표시하지 않는다. 세션 만료 시 내용을 지우고 운영자 로그인으로 이동한다. 역할이 회수되면 기존 상세와 필터 결과를 지운다. 허용된 빈 결과, 접근 거부, 서비스 오류는 서로 다른 상태로 표시한다. 민감 작업 응답이 유실되면 처리 결과를 확인할 때까지 상태를 미확정으로 표시한다.

실제 상세 화면을 연결할 때 첫 열에 상세 링크를 둔다. 키보드 Enter, 직접 URL, 뒤로가기, 접근 회수 후 재방문을 검증한다. 기존 승인 ZIP의 390px 테스트에서 Enter는 여섯 상세 화면 모두 열지 못했다. 이후 Admin 시안에서는 여섯 화면 모두 Enter·Space로 열리고 목록 복귀 시 원래 버튼에 포커스가 돌아왔다. 검증한 내보내기의 SHA-256은 `60bbe4470ebb825b3cecaa96db7b4572e3764f9fbaf413717b29178c8baccecb`이다. 이 근거의 적용 범위는 Admin 상세 동작이다. 390px에서는 표의 스크롤을 표 컨테이너에 제한하고, 한·영·일과 밝은·어두운 테마에서 필터와 포커스 복귀를 확인한다. [시안 검증 기록](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7057177880)

## 목록·상세 상태 검증

| 상태 | 표시와 다음 행동 | 확인 근거 |
| --- | --- | --- |
| 로딩 | 제목과 진행 상태를 제공하고 동작은 데이터와 허용 작업 확인 뒤 표시 | 응답을 지연하고 이전 화면의 목록과 제목이 남는지 확인 |
| 빈 결과 | 적용 중인 검색·필터를 유지하고 조건 초기화 동작을 제공 | 빈 데이터와 필터 불일치 사례를 각각 확인 |
| 조회 실패 | 오류와 조회 재시도를 제공 | 조회가 실패한 뒤 정상 응답으로 돌아오는지 확인 |
| 미인증 | 화면 데이터를 지우고 운영자 로그인으로 이동 | 직접 진입, 세션 만료, 뒤로가기 |
| 접근 거부 | 역할에 필요한 접근을 안내한다. 대상 데이터와 변경 버튼을 제거 | 역할 변경 후 재조회와 서버의 대상별 거부를 확인 |
| 정상 표시 | 허용된 목록·상세와 동작만 표시 | 키보드 Enter로 상세 진입, 주소 복사 후 재접속, 뒤로가기로 필터 복원 |

민감 작업의 화면은 요청을 보낸 시점과 서버가 처리 결과를 확인한 시점을 구분한다. 처리 중에는 중복 제출을 막는다. 완료는 서버 확인 응답을 받은 뒤 표시한다. 거부는 사용자에게 제공 가능한 사유와 해결 경로를 표시한다. 현재 구현은 민감 작업 완료의 업무 오류(대상 없음, 상태 충돌)를 401로 합쳐 응답하므로 화면이 거부 사유를 구분해 표시하지 못한다(결함, 미수정. [확인된 결함](operator-role-action-menu-api.md)의 C1). 결과를 확인할 수 없으면 작업별 확인 경로를 쓴다. 결제 취소는 서버가 발급한 작업 ID로 대사하고, 감사 내보내기는 작업 ID와 일치하는 감사 기록으로 확인한다. 릴리스 격리·복원과 역할 변경에는 상관 ID가 없으므로 대상의 현재 상태를 다시 조회해 확인한다. 상태가 확인되거나 서버가 중복 처리를 방지하는 경우에 재시도를 제공한다. 조회 계약이 없는 작업은 화면에서 활성화하지 않는다.

감사 이벤트는 퇴사 처리 뒤에도 안정 운영자 ID로 연결한다. 보안·운영 책임자가 보존 기간과 폐기 절차를 확정하고, 감사 열람과 내보내기는 정책 확정 및 실제 감사 기록 검증 뒤 노출한다. 결제 효과는 [#585](https://github.com/object-so/swiftregistry-io/issues/585), 격리·민감 작업의 결과 확인과 감사 실행은 [#595](https://github.com/object-so/swiftregistry-io/issues/595)에서 검증한다.


### 감사 조회와 내보내기

조회는 최근 기록을 기본 50건, 최대 100건 반환한다. 내보내기는 재인증을 완료한 시점의 최근 최대 1,000건을 JSON 파일로 제공한다. 작업 ID는 내보내기 감사 이벤트의 대상 ID와 일치한다. 파일에는 사유, 자격 증명, 인증 원문이 포함되지 않는다. 화면에서 전송 결과를 확인하지 못하면 같은 화면에서 다시 제출할 수 없고, 감사 로그의 내보내기 기록으로 결과를 확인한다.

검색, 기간별 내보내기, 보존·폐기, 실제 운영 배포는 별도 수용 근거가 필요하다.
