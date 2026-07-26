#!/usr/bin/env bash
# Swift Registry — Route 53 A 레코드를 현재 공인 IP 로 맞춘다 (#115).
#
# 배포 호스트의 공인 IP 가 고정인지 확정하는 데 시간을 쓰는 대신, **고정이든 아니든 상관없게**
# 만든다. IP 가 바뀌지 않으면 이 스크립트는 아무것도 하지 않는다(변경 시에만 UPSERT).
#
#   ./scripts/route53-ddns.sh                 # 실제 반영
#   DRY_RUN=1 ./scripts/route53-ddns.sh       # 조회·비교만
#
# systemd timer 예시(5분마다):
#   [Unit] Description=Route53 DDNS
#   [Service] Type=oneshot
#   ExecStart=/opt/swiftregistry/scripts/route53-ddns.sh
#   EnvironmentFile=/etc/swiftregistry/ddns.env
#
# 필요한 IAM 권한은 **해당 호스팅 영역에 대한 ChangeResourceRecordSets 뿐**이다.
# 광범위한 route53:* 를 주지 말 것 — 이 자격증명은 인터넷에 노출된 호스트에 상주한다.
#   {
#     "Version": "2012-10-17",
#     "Statement": [
#       { "Effect": "Allow", "Action": "route53:ChangeResourceRecordSets",
#         "Resource": "arn:aws:route53:::hostedzone/ZONEID" },
#       { "Effect": "Allow", "Action": ["route53:ListResourceRecordSets","route53:GetChange"],
#         "Resource": "*" }
#     ]
#   }

set -euo pipefail

: "${HOSTED_ZONE_ID:?HOSTED_ZONE_ID 필요 — Route 53 호스팅 영역 ID}"
: "${DDNS_RECORDS:?DDNS_RECORDS 필요 — 공백 구분 FQDN 목록}"
TTL="${TTL:-60}"
DRY_RUN="${DRY_RUN:-}"

log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$1"; }

# 공인 IP 조회. 단일 제공자에 의존하면 그쪽 장애가 곧 잘못된 갱신이 되므로 2곳을 대조한다.
fetch_ip() { curl -sS --max-time 10 "$1" 2>/dev/null | tr -d '[:space:]'; }

ip_a="$(fetch_ip https://api.ipify.org || true)"
ip_b="$(fetch_ip https://ifconfig.me/ip || true)"

is_ipv4() { printf '%s' "$1" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$'; }

if ! is_ipv4 "$ip_a"; then
	log "ERROR: 1차 IP 조회 실패(응답: '${ip_a}') — 갱신하지 않는다"
	exit 1
fi
if ! is_ipv4 "$ip_b"; then
	log "WARN: 2차 IP 조회 실패 — 1차만으로는 갱신하지 않는다(오탐 방지)"
	exit 1
fi
if [ "$ip_a" != "$ip_b" ]; then
	log "WARN: 두 제공자의 응답이 다르다($ip_a vs $ip_b) — 과도기로 보고 갱신하지 않는다"
	exit 1
fi

current="$ip_a"
log "현재 공인 IP: $current"

changes=""
for fqdn in $DDNS_RECORDS; do
	existing="$(aws route53 list-resource-record-sets \
		--hosted-zone-id "$HOSTED_ZONE_ID" \
		--query "ResourceRecordSets[?Name=='${fqdn}.' && Type=='A'].ResourceRecords[0].Value | [0]" \
		--output text 2>/dev/null || echo "None")"

	if [ "$existing" = "$current" ]; then
		log "  $fqdn — 변경 없음"
		continue
	fi
	log "  $fqdn — ${existing} → ${current} (갱신 대상)"
	changes="${changes}{\"Action\":\"UPSERT\",\"ResourceRecordSet\":{\"Name\":\"${fqdn}\",\"Type\":\"A\",\"TTL\":${TTL},\"ResourceRecords\":[{\"Value\":\"${current}\"}]}},"
done

if [ -z "$changes" ]; then
	log "모든 레코드가 이미 최신이다 — 아무것도 하지 않는다"
	exit 0
fi

batch="{\"Comment\":\"swiftregistry ddns\",\"Changes\":[${changes%,}]}"

if [ -n "$DRY_RUN" ]; then
	log "DRY_RUN — 아래 배치를 전송하지 않는다:"
	printf '%s\n' "$batch"
	exit 0
fi

aws route53 change-resource-record-sets \
	--hosted-zone-id "$HOSTED_ZONE_ID" \
	--change-batch "$batch" \
	--query 'ChangeInfo.Id' --output text
log "갱신 완료"
