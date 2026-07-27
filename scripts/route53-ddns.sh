#!/usr/bin/env bash
# Swift Registry — Route 53 A 레코드를 현재 공인 IP 로 맞춘다 (#115).
#
# 배포 호스트의 공인 IP 가 고정인지 확정하는 데 시간을 쓰는 대신, **고정이든 아니든 상관없게**
# 만든다. IP 가 바뀌지 않으면 이 스크립트는 아무것도 하지 않는다(변경 시에만 UPSERT).
#
#   ./scripts/route53-ddns.sh                 # 실제 반영
#   DRY_RUN=1 ./scripts/route53-ddns.sh       # 조회·비교만
#
# 🔴 **이 스크립트는 스스로 반복하지 않는다 — 스케줄러를 반드시 함께 설치해야 한다.**
# 아래는 유닛 **두 개**다. `.service` 만 넣으면 한 번 돌고 끝나며(이전 판의 예시가 그랬다),
# IP 가 바뀌어도 레코드가 갱신되지 않는다 — "DDNS 를 설정했다"고 믿는 상태로 서비스가 죽는다.
#
#   /etc/systemd/system/swiftregistry-ddns.service
#     [Unit]
#     Description=Route53 DDNS for swiftregistry
#     After=network-online.target
#     Wants=network-online.target
#     [Service]
#     Type=oneshot
#     EnvironmentFile=/etc/swiftregistry/ddns.env
#     ExecStart=/opt/swiftregistry/scripts/route53-ddns.sh
#
#   /etc/systemd/system/swiftregistry-ddns.timer
#     [Unit]
#     Description=Run Route53 DDNS every 5 minutes
#     [Timer]
#     OnBootSec=2min
#     OnUnitActiveSec=5min
#     Unit=swiftregistry-ddns.service
#     [Install]
#     WantedBy=timers.target
#
#   설치·확인:
#     sudo systemctl daemon-reload
#     sudo systemctl enable --now swiftregistry-ddns.timer
#     systemctl list-timers swiftregistry-ddns.timer   # ← NEXT/LEFT 가 보여야 실제로 걸린 것이다
#     journalctl -u swiftregistry-ddns.service -n 20
#
# 필요한 IAM 권한은 **두 가지**다 — 해당 영역의 `ChangeResourceRecordSets` **와**
# `ListResourceRecordSets`. 이 스크립트는 갱신 전에 반드시 현재 값을 조회하므로,
# "변경 권한만 주면 된다"고 읽고 읽기 권한을 빼면 **모든 조회가 거부되어 레코드가 전부
# 건너뛰어지고 타이머가 DNS 를 한 번도 갱신하지 못한 채 실패**한다.
# 광범위한 route53:* 는 주지 말 것 — 이 자격증명은 인터넷에 노출된 호스트에 상주한다.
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

# 🔴 `.io`와 `.net`은 **서로 다른 호스팅 영역**이다. Route 53의 change batch는 단일 영역으로
# 스코프되므로, 두 도메인의 레코드를 한 배치에 담아 하나의 zone ID로 보내면 거부된다 —
# 그러면 IP가 바뀌었을 때 한쪽(또는 양쪽) 도메인이 낡은 주소를 가리킨 채 남는다.
# 그래서 **영역별 매핑**을 받는다.
#
#   DDNS_ZONES="Z123ABC=swiftregistry.io,www.swiftregistry.io,app.swiftregistry.io,registry.swiftregistry.io
#               Z456DEF=swiftregistry.net,www.swiftregistry.net"
#
# (영역 하나당 한 줄 또는 공백 구분. 각 항목은 `<ZONE_ID>=<FQDN>[,<FQDN>...]`)
: "${DDNS_ZONES:?DDNS_ZONES 필요 — \"<ZONE_ID>=<fqdn>[,<fqdn>...]\" 항목들(공백/줄바꿈 구분)}"
TTL="${TTL:-60}"
# 🔴 **정확히 `1` 만 dry-run 이다.** "비어 있지 않으면 참"으로 두면 서비스 매니저나 운영자가
# dry-run 을 **끄려고** 넣은 `DRY_RUN=0`·`false` 가 오히려 dry-run 을 켠다 — 그러면 IP 가 바뀌어도
# UPSERT 를 전부 건너뛰고 **성공으로 종료**해, 낡은 DNS 를 유지하면서 타이머는 정상으로 보인다.
# (`ACK_SHARED_DOCKER_DAEMON`·`ALLOW_STAGING_CERT` 와 같은 계열 — 이 저장소에서 세 번째다.)
DRY_RUN="${DRY_RUN:-}"

log() { printf '%s %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$1"; }

# 🔴 이 검증은 **`log()` 정의 뒤**에 있어야 한다. 위쪽에 두면 `log` 가 아직 함수가 아니라서
# macOS 에서는 시스템 `/usr/bin/log` 로, Linux 에서는 command-not-found 로 떨어진다 —
# 후자는 `set -e` 하에서 **exit 127**이라 Route 53 를 조회조차 못 하고 죽는다(IP 가 바뀌어도
# DNS 가 낡은 채 남는다). 실제로 한 번 이렇게 넣었다가 잡혔고, 그때 macOS 의 `log` 가 인자를
# 되울린 usage 에러를 내 경고로 오인해 검증까지 통과했다.
if [ -n "$DRY_RUN" ] && [ "$DRY_RUN" != "1" ]; then
	log "WARN: DRY_RUN=$DRY_RUN 은 무시한다(정확히 \"1\" 만 dry-run). 실제 반영을 진행한다"
	DRY_RUN=""
fi

# 공인 IP 조회. 단일 제공자에 의존하면 그쪽 장애가 곧 잘못된 갱신이 되므로 2곳을 대조한다.
#
# 🔴 `-4` 로 **IPv4 를 강제**한다. 듀얼스택 호스트에서는 두 제공자 모두 IPv6 로 도달할 수 있고
# 그러면 호스트의 IPv6 주소를 돌려준다 — 아래 `is_ipv4` 검증이 실패해 스크립트가 중단되므로,
# IPv4 연결이 멀쩡한데도 타이머가 **A 레코드를 영영 갱신하지 못한다**. A 레코드는 정의상
# IPv4 이므로 조회도 IPv4 로 해야 한다(AAAA 를 다루게 되면 별도 경로로 분리할 것).
# 🔴 **프록시를 반드시 우회한다.** 이 스크립트가 묻는 것은 "인터넷에서 보이는 **이 호스트**의
# 주소"인데, `HTTPS_PROXY`/`http_proxy` 가 설정돼 있으면 두 조회가 **같은 프록시를 통과해 프록시의
# egress 주소로 나란히 일치**한다. 두 소스가 일치한다는 것이 이 스크립트의 유일한 신뢰 근거이므로
# 검증을 통과하고, 그 무관한 IP 로 **세 서비스 호스트의 A 레코드를 전부 UPSERT** 해 서비스를
# 통째로 내린다. 교차검증이 오히려 오류를 확증해 주는 구조다.
# `--noproxy '*'` 는 no-proxy 목록을 전체로 지정해 모든 호스트에 프록시를 쓰지 않게 한다.
fetch_ip() { curl -4 -sS --noproxy '*' --max-time 10 "$1" 2>/dev/null | tr -d '[:space:]'; }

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

# 영역별로 **따로** 배치를 만들어 각각 전송한다.
# 🔴 "변경이 발견됐는가"(found_changes)와 "실제로 전송했는가"(updated_any)를 **분리**한다.
# 하나로 묶으면 DRY_RUN에서 변경을 찾고도 전송을 건너뛰므로 마지막에 "이미 최신"이라고
# 보고하게 되어, 운영자가 실제 갱신이 불필요하다고 오판할 수 있다.
found_changes=0
updated_any=0
failed=0

for entry in $DDNS_ZONES; do
	zone="${entry%%=*}"
	records="${entry#*=}"
	if [ "$zone" = "$entry" ] || [ -z "$zone" ] || [ -z "$records" ]; then
		log "ERROR: DDNS_ZONES 항목 형식 오류 — '<ZONE_ID>=<fqdn>[,<fqdn>...]' 이어야 한다: '$entry'"
		failed=1
		continue
	fi

	log "영역 $zone"
	changes=""
	# 콤마 구분 FQDN 순회(IFS를 지역적으로 바꿔 공백 구분과 섞이지 않게 한다).
	old_ifs="$IFS"
	IFS=','
	for fqdn in $records; do
		IFS="$old_ifs"
		[ -n "$fqdn" ] || continue
		# 🔴 **조회 실패와 "레코드 없음"을 구분한다.** `|| echo "None"` 으로 뭉개면 throttling·
		# 자격증명 만료·네트워크 오류가 전부 "레코드가 없다"로 읽혀, 실제로는 이미 올바른 IP를
		# 가리키는 레코드에 불필요한 UPSERT를 쏘거나(변경 API 호출 낭비 + 잘못된 "갱신했다" 로그),
		# 더 나쁘게는 조회가 안 되는 상태에서 **모든 FQDN을 갱신 대상으로 착각**한다.
		# 종료 코드를 별도로 잡아 실패면 그 영역을 건너뛴다.
		# 🔴 **레코드 셋 전체를 비교한다.** `ResourceRecords[0].Value` 는 첫 값만 보므로,
		# 값이 여러 개인 A 레코드에서 첫 값이 우연히 현재 IP 와 같으면 "변경 없음" 으로 보고하고
		# **나머지 낡은 주소가 DNS 에 그대로 남는다** — 트래픽 일부가 계속 옛 호스트로 간다.
		# 전체 값을 개행 구분으로 받아, 값이 정확히 하나이고 그것이 현재 IP 일 때만 최신으로 본다.
		if existing="$(aws route53 list-resource-record-sets \
			--hosted-zone-id "$zone" \
			--query "ResourceRecordSets[?Name=='${fqdn}.' && Type=='A'].[TTL,ResourceRecords[].Value]" \
			--output text 2>&1)"; then
			:
		else
			log "  ERROR: $fqdn 레코드 조회 실패 — 갱신하지 않는다(응답: ${existing})"
			failed=1
			IFS=','
			continue
		fi
		# `--output text` 는 여러 값을 **탭**으로 이어 붙인다. 공백류를 한 칸으로 정규화해
		# "값이 하나이고 그것이 현재 IP" 인 경우만 최신으로 판정한다.
		# 🔴 **TTL 도 비교 대상이다.** 값만 보면 주소는 같고 TTL 만 다른 레코드에서 UPSERT 를
		# 건너뛰어, `TTL` 환경변수를 바꿔도 DNS 에 영영 반영되지 않는다(설정을 고쳤는데 아무 일도
		# 일어나지 않는, 알아채기 어려운 부류).
		# `--output text` 는 `[TTL, 값들]` 을 탭으로 이어 붙이므로 첫 필드가 TTL 이다.
		existing_norm="$(printf '%s' "$existing" | tr '\t\n' '  ' | tr -s ' ' | sed 's/^ *//; s/ *$//')"
		if [ "$existing_norm" = "${TTL} ${current}" ]; then
			log "  $fqdn — 변경 없음"
		else
			# 빈 문자열은 aws CLI 가 "매칭 레코드 없음"에 대해 내는 정상 응답이다(위에서 조회 성공을
			# 이미 확인했으므로 여기서는 진짜 부재를 뜻한다) — 최초 생성 경로다.
			# 값이 여러 개면 UPSERT 가 셋 전체를 현재 IP 하나로 교체하므로 낡은 값도 함께 사라진다.
			log "  $fqdn — ${existing_norm:-<없음>} → ${current} (갱신 대상)"
			changes="${changes}{\"Action\":\"UPSERT\",\"ResourceRecordSet\":{\"Name\":\"${fqdn}\",\"Type\":\"A\",\"TTL\":${TTL},\"ResourceRecords\":[{\"Value\":\"${current}\"}]}},"
		fi
		IFS=','
	done
	IFS="$old_ifs"

	if [ -z "$changes" ]; then
		log "  → 이 영역은 이미 최신"
		continue
	fi

	found_changes=1
	batch="{\"Comment\":\"swiftregistry ddns\",\"Changes\":[${changes%,}]}"
	if [ -n "$DRY_RUN" ]; then
		log "  DRY_RUN — 전송하지 않는다:"
		printf '%s\n' "  $batch"
		continue
	fi

	# 한 영역이 실패해도 나머지 영역은 계속 갱신한다 — 한쪽 실패로 다른 도메인까지
	# 낡은 주소로 남기지 않기 위해서다. 종료 코드로 실패를 알린다.
	if aws route53 change-resource-record-sets \
		--hosted-zone-id "$zone" --change-batch "$batch" \
		--query 'ChangeInfo.Id' --output text; then
		updated_any=1
	else
		log "  ERROR: 영역 $zone 갱신 실패"
		failed=1
	fi
done

if [ "$failed" -ne 0 ]; then
	log "일부 영역 갱신에 실패했다"
	exit 1
fi
if [ "$found_changes" -eq 0 ]; then
	log "모든 영역이 이미 최신 — 아무것도 하지 않았다"
elif [ "$updated_any" -eq 1 ]; then
	log "갱신 완료"
else
	# 변경은 있었지만 전송하지 않은 경우 = DRY_RUN. "최신"이라고 말하면 안 된다.
	log "DRY_RUN — 갱신 대상이 있었으나 전송하지 않았다. 실제 반영하려면 DRY_RUN 없이 다시 실행할 것"
fi
exit 0
