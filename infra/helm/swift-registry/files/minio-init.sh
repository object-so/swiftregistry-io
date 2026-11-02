# mainabec minio-init snapshot: dollar unescaping, endpoint binding and identifier-log removal.
set -e
LC_ALL=C
export LC_ALL
# mc's non-TTY readers accept one bounded line; reject bytes they cannot preserve.
read_credential() {
  value="$(cat "$1" && printf '.')"; value=${value%.}
  clean="$(tr '\000-\037\177' '?' < "$1" && printf '.')"; clean=${clean%.}
  if [ -z "$value" ] || [ "$value" != "$clean" ] || [ "${#value}" -gt 2048 ]; then
    echo "Credential must be nonempty, at most 2048 bytes, and contain no control bytes" >&2
    return 1
  fi
  printf '%s' "$value"
}
MINIO_ROOT_USER="$(read_credential /run/secrets/minio_root_user)"
MINIO_ROOT_PASSWORD="$(read_credential /run/secrets/minio_root_password)"
S3_ACCESS_KEY_ID="$(read_credential /run/secrets/s3_access_key_id)"
S3_SECRET_ACCESS_KEY="$(read_credential /run/secrets/s3_secret_access_key)"
[ -n "$MINIO_ROOT_USER" ] && [ -n "$MINIO_ROOT_PASSWORD" ] && [ -n "$S3_ACCESS_KEY_ID" ] && [ -n "$S3_SECRET_ACCESS_KEY" ] \
  || { echo "🔴 시크릿 파일이 비어 있다 — MinIO 에는 아직 아무것도 하지 않았다"; exit 1; }
i=0
until printf '%s\n%s\n' "$MINIO_ROOT_USER" "$MINIO_ROOT_PASSWORD" | mc alias set local "$MINIO_ENDPOINT" >/dev/null 2>&1; do
  i=$((i+1)); [ $i -gt 30 ] && echo "minio 준비 대기 시간 초과" && exit 1
  echo "minio 준비 대기 중... ($i)"; sleep 2
done
case "$S3_ACCESS_KEY_ID" in
  -*)
    echo "🔴 S3_ACCESS_KEY_ID 가 '-' 로 시작한다. mc 가 이를 옵션으로 해석해 폐기 명령이 어긋난다."
    echo "   MinIO 에는 아직 아무것도 만들지 않았다 — 다시 생성할 것: openssl rand -hex 32"
    exit 1
    ;;
  *[\"\\\<\>\&/=,]*)
    echo "🔴 S3_ACCESS_KEY_ID 에 쓸 수 없는 문자가 있다."
    echo "   제약 셋: JSON 추출(\" \\ < > &) · SigV4 스코프(/) · MinIO 예약문자(= ,)."
    echo "   MinIO 에는 아직 아무것도 만들지 않았다 — 다시 생성할 것: openssl rand -hex 32"
    exit 1
    ;;
esac
mc admin user list local --json > /tmp/pre.json 2>/dev/null
while IFS= read -r line; do
  case "$line" in *'"accessKey":"'*) ;; *) continue ;; esac
  case "$line" in *'"policyName":"'*) ;; *) continue ;; esac
  case "$line" in *'"userStatus":"'*) ;; *) continue ;; esac
  u=${line#*'"accessKey":"'};  u=${u%%'"'*}
  pl=${line#*'"policyName":"'}; pl=${pl%%'"'*}
  stt=${line#*'"userStatus":"'}; stt=${stt%%'"'*}
  [ "$pl" = "swiftregistry-api" ] || continue
  [ "$stt" = "enabled" ] || continue
  case "$u" in
    -*|*[\"\\\<\>\&/=,]*)
    echo "기존 API 계정의 access key 문자를 안전하게 처리할 수 없다"
      echo "   이 상태로 진행하면 새 자격증명을 만든 뒤 폐기에 실패해 **옛 키와 새 키가 둘 다 살아남고**,"
      echo "   api 가 minio-init 완료에 의존하므로 스택이 기동하지 못한다. 아직 아무것도 바꾸지 않았다."
      echo "   그 계정을 먼저 정리할 것: mc admin user remove <alias> '<정확한 access key>'"
      exit 1
      ;;
  esac
done < /tmp/pre.json

mc mb --ignore-existing "local/$S3_BUCKET_ARTIFACTS" >/dev/null 2>&1 || { echo "아티팩트 버킷 준비 실패"; exit 1; }
mc mb --ignore-existing "local/$S3_BUCKET_STATIC" >/dev/null 2>&1 || { echo "정적 버킷 준비 실패"; exit 1; }

mc version enable "local/$S3_BUCKET_ARTIFACTS" >/dev/null 2>&1 || { echo "버킷 버전 관리 준비 실패"; exit 1; }

cat > /tmp/api-policy.json <<POLICY
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow",
      "Action": ["s3:ListBucket", "s3:ListBucketMultipartUploads"],
      "Resource": ["arn:aws:s3:::$S3_BUCKET_ARTIFACTS"] },
    { "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject",
                 "s3:ListMultipartUploadParts", "s3:AbortMultipartUpload"],
      "Resource": ["arn:aws:s3:::$S3_BUCKET_ARTIFACTS/*"] }
  ]
}
POLICY

mc admin policy create local swiftregistry-api /tmp/api-policy.json >/dev/null 2>&1 \
  || mc admin policy add local swiftregistry-api /tmp/api-policy.json >/dev/null 2>&1 \
  || { echo "API 정책 준비 실패"; exit 1; }

if mc admin user info local "$S3_ACCESS_KEY_ID" >/dev/null 2>&1; then
  echo "  · API 사용자가 이미 있다 — 시크릿을 현재 값으로 재설정한다"
  mc admin user remove local "$S3_ACCESS_KEY_ID" >/dev/null 2>&1 \
    || { echo "  🔴 기존 API 사용자 제거 실패 — 시크릿 회전이 반영되지 않는다"; exit 1; }
fi
printf '%s\n%s\n' "$S3_ACCESS_KEY_ID" "$S3_SECRET_ACCESS_KEY" | mc admin user add local >/dev/null 2>&1 \
  || { echo "  🔴 API 사용자 생성 실패"; exit 1; }
mc admin policy attach local swiftregistry-api --user "$S3_ACCESS_KEY_ID" >/dev/null 2>&1 \
  || mc admin policy set local swiftregistry-api "user=$S3_ACCESS_KEY_ID" >/dev/null 2>&1

mc admin user list local --json > /tmp/users.json 2>/dev/null
revoke_failed=0
while IFS= read -r line; do
  case "$line" in *'"accessKey":"'*) ;; *) continue ;; esac
  case "$line" in *'"policyName":"'*) ;; *) continue ;; esac
  case "$line" in *'"userStatus":"'*) ;; *) continue ;; esac
  user=${line#*'"accessKey":"'};  user=${user%%'"'*}
  pol=${line#*'"policyName":"'};  pol=${pol%%'"'*}
  st=${line#*'"userStatus":"'};   st=${st%%'"'*}
  [ -n "$user" ] || continue
  [ "$pol" = "swiftregistry-api" ] || continue
  [ "$st" = "enabled" ] || continue
  [ "$user" != "$S3_ACCESS_KEY_ID" ] || continue
  case "$user" in
    -*|*[\"\\\<\>\&/=,]*)
      echo "  🔴 이전 계정의 access key 에 예상 밖 문자가 있어 안전하게 식별할 수 없다"
      echo "     (JSON 이스케이프를 셸로 디코드할 수 없다. MinIO 콘솔에서 직접 폐기할 것)"
      revoke_failed=1
      continue
      ;;
  esac
  echo "기존 API 서비스 계정을 비활성화한다"
  mc admin user disable local "$user" >/dev/null 2>&1 || { echo "  🔴 비활성화 실패"; revoke_failed=1; }
done < /tmp/users.json
if [ "$revoke_failed" -ne 0 ]; then
  echo "🔴 이전 API 자격증명을 무효화하지 못했다 — 옛 키가 아직 아티팩트 버킷에 쓸 수 있다."
  echo "   배포를 성공으로 보고하지 않는다. MinIO 상태를 확인하고 다시 실행할 것."
  exit 1
fi

echo "MinIO ready: buckets + least-privilege API user"
