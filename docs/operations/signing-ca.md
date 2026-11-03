# 레지스트리 서명 CA 운영

게시자 개인키는 게시자 컴퓨터에서 생성하며 레지스트리에 전송하지 않는다. 서버에는 루트 CA
개인키만 파일로 제공한다. CA ID는 인증서 DER의 SHA-256 지문, 버전은 인증서 serial이다.
서버는 CSR의 서명을 검증하고 P-256 키만 발급한다. SwiftPM 게시 서명 검증 형식이
ECDSA P-256이기 때문이다.

## 생성과 파일 권한

운영자가 격리된 관리 환경에서 실행한다. 아래 명령은 저장소에서 실행하거나 결과를 커밋하지 않는다.

```sh
umask 077
openssl ecparam -genkey -name prime256v1 -noout -out registry-ca.key
openssl req -new -x509 -sha256 -key registry-ca.key -out registry-ca.crt -days 3650 \
  -subj '/CN=Swift Registry Signing CA' \
  -addext 'basicConstraints=critical,CA:TRUE' \
  -addext 'keyUsage=critical,keyCertSign,cRLSign'
chmod 0400 registry-ca.key registry-ca.crt
```

`SIGNING_CA_KEY_FILE`에 PEM P-256 개인키 파일, `SIGNING_CA_CERT_FILE`에 인증서 파일 경로를
설정하고 컨테이너에 읽기 전용으로 마운트한다. Compose는 `SIGNING_CA_DIR`을
`/run/signing-ca:ro`에 마운트하므로 환경변수 파일 경로는 컨테이너 기준으로 지정한다.
예: `SIGNING_CA_KEY_FILE=/run/signing-ca/registry-ca.key`,
`SIGNING_CA_CERT_FILE=/run/signing-ca/registry-ca.crt`. 이전 묶음은 선택 사항이다. 키 파일에 쓰기 비트가 있거나 키와 인증서가
일치하지 않으면 발급하지 않는다. 둘 다 미설정이면 발급 API는 503이다. 한쪽만 설정하거나
손상된 경우에도 503으로 닫힌다. 키 내용, CSR 원문, 파일 경로를 로그나 이슈에 복사하지 않는다.
CA 잔여 유효기간이 365일 미만이면 365일 리프를 만들지 않고 503을 반환한다.

## 발급과 명시적 승인

1. 게시자가 로컬에서 키와 CSR을 만든다.
2. 조직 owner가 `POST /api/orgs/:id/signing/csr`에 `{csrPEM}`을 보낸다.
3. 발급 인증서는 차단 상태와 pending 요청으로 저장된다. CSR의 subject와 확장은 복사하지 않는다.
   subject는 인증된 조직의 slug와 이름으로 고정하며 리프는 365일, EKU는 codeSigning이다.
4. owner가 별도로 `POST /api/orgs/:id/signing/trust-roots/registry-ca`를 호출해 현재·이전 루트를
   등록한다. 발급만으로 조직의 신뢰를 변경하지 않는다.
5. 기존 certificate-requests decision API로 발급 인증서를 승인한다.

## 백업과 복원

CA 키·현재 인증서·이전 인증서 묶음은 버전과 지문을 함께 기록해 암호화된 오프라인 백업에 보존한다.
백업 접근 권한은 운영 CA 담당자에게 제한한다. 재설치나 배포 시 키를 새로 생성하지 않는다.
복원 시 같은 파일을 0400 권한으로 복원하고 읽기 전용 마운트, 키와 인증서 일치, 지문·serial을
확인한다. 조직 루트·승인·폐기 이력을 담는 DB도 함께 복원한다. 복원 후 별도 테스트 환경에서
발급과 기존 서명 검증을 확인한다. 배포 성공만으로 복구 검증을 완료 처리하지 않는다.

## 순차 교체

1. 새 키와 새 serial의 CA 인증서를 생성하고 별도로 백업한다.
2. 이전 공개 CA 인증서들을 PEM으로 이어 붙여 `SIGNING_CA_PREVIOUS_CERTS_FILE`로 제공한다.
   이전 개인키는 서버에 제공하지 않는다.
3. 현재 키·인증서 파일을 새 쌍으로 전환한다. 이후 발급은 새 CA만 사용한다.
4. 각 조직 owner가 registry-ca 승인 API를 명시 호출해 새·이전 루트를 등록한다. 이미 등록된
   이전 루트는 유지되므로 이전 CA로 발급한 서명도 검증할 수 있다.
5. 새 인증서의 발급·승인·게시와 이전 인증서의 서명을 확인한다. 이전 루트 제거는 기존 서명에
   영향을 주므로 별도 결정과 검증 없이 삭제하지 않는다.

실패 시 이전 파일 쌍으로 되돌리고 기존 DB 루트를 유지한다. 새 인증서로 이미 게시했다면
새 공개 루트도 보존한다. 키 교체는 기존 인증서 폐기를 대신하지 않는다.

## 유출 시 폐기와 교체

즉시 발급을 중지하고 유출 키를 격리한다. 영향받은 조직 owner가 관련 인증서에
`POST /api/orgs/:id/signing/certificates/:certID/revoke {reason}`을 호출한다. 같은 공개키로
재발급한 인증서도 폐기되며 재활성화할 수 없다. 게시 검증과 저장 직전 상태 검사에서 거부한다.
공개 `GET /api/signing/crl`은 serial·issuer·폐기 시각·사유의 JSON 목록이다(X.509 DER CRL 아님).
폐기 사유에 개인정보나 비밀을 넣지 않는다.

새 CA 쌍으로 교체하고 각 조직에서 유출 CA 신뢰 루트를 삭제한다. 유출 CA를 이전 루트 묶음에
남기지 않는다. 새 게시자 키로 발급·루트 승인·인증서 승인을 다시 한다. 과거 릴리스와 감사를
삭제하지 말고 영향 범위·회수·재게시 여부를 별도로 기록한다.
