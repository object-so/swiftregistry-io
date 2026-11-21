# 운영자 콘솔 화면 계약

운영자 콘솔의 개요·정책은 언어별 `/{locale}/operator` 아래에서 제공한다. 기존 호스트 제한과 별도 운영자 세션은 [운영자 인증](operator-authentication.md)을 따른다. 화면의 작업 버튼은 [운영자 인가](operator-authorization.md)의 서버 동작 키가 있을 때 제공한다.

| 화면 | 현재 연결 | 목록·상세 구현의 조건 |
| --- | --- | --- |
| 개요 | `operatorMe`, `#operator-overview` | 본인 계정과 활성 역할만 표시. 운영 집계에는 별도 조회 계약 필요 |
| 조직·사용자 | 승인 시안의 `orgDetail`, `userDetail` | 운영자 전용 검색·대상 범위·최소 응답 필드 확정 |
| 패키지·릴리스 | 승인 시안의 `pkgDetail` | 조회 범위와 릴리스 가시성 확인. 격리·해제는 [#595](https://github.com/object-so/swiftregistry-io/issues/595)와 연계 |
| 가져오기·미러·작업 | 승인 시안의 `jobDetail` | 작업 상태·재시도·회수 후 재인가를 [#606](https://github.com/object-so/swiftregistry-io/issues/606)과 연계 |
| 보안 사건 | 승인 시안의 `incidentDetail` | 사건 목록·상세의 역할과 대상 범위, 변경 감사 확정 |
| 구독·결제 | 승인 시안의 `orderDetail` | 운영자용 조회 권한과 필드 확정. 환불 상태는 결제사 대조 결과 사용 |
| 상태·공지 | 공개 상태 조회 | 운영자 쓰기의 권한과 변경 기록을 별도 검증 |
| 감사 로그 | 운영자 감사 이벤트 저장 | 읽기·검색·내보내기 자체를 감사한다. 보존·폐기 정책 확정 후 공개 |
| 운영자 정책 | `#operator-policy`, `operatorActionOptions`, `completeOperatorAction` | 서버가 허용한 초대·취소·역할 부여·회수. 대상과 사유를 바인딩한 UV 패스키 확인 |
| 최초 설정·비상 복구 | `/{locale}/operator-recovery` | 최초 설정과 전원 잠금 복구는 [로컬 운영 절차](operator-bootstrap-contract.md)에 따른다 |

로그인 확인 중에는 계정별 내용을 표시하지 않는다. 세션 만료 시 내용을 지우고 운영자 로그인으로 이동한다. 역할이 회수되면 기존 상세와 필터 결과를 지운다. 허용된 빈 결과, 접근 거부, 서비스 오류는 서로 다른 상태로 표시한다. 민감 작업 응답이 유실되면 처리 결과를 확인할 때까지 상태를 미확정으로 표시한다.

실제 상세 화면을 연결할 때 첫 열에 상세 링크를 둔다. 키보드 Enter, 직접 URL, 뒤로가기, 접근 회수 후 재방문을 검증한다. 승인 ZIP의 390px 테스트에서 클릭은 여섯 상세 화면 모두 열었고 Enter는 여섯 화면 모두 열지 못했다. 390px에서는 표의 스크롤을 표 컨테이너에 제한하고, 한·영·일과 밝은·어두운 테마에서 필터와 포커스 복귀를 확인한다. [시안 검증 기록](https://github.com/object-so/swiftregistry-io/issues/594#issuecomment-7056916219)
