#!/usr/bin/env bash
# Disposable local proof only. Never point this at an existing cluster or production DB.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
for tool in kind kubectl helm docker python3 openssl swift; do command -v "$tool" >/dev/null; done
# All Kubernetes operations use a private kubeconfig, and Docker must be local.
endpoint="${DOCKER_HOST:-$(docker context inspect --format '{{.Endpoints.docker.Host}}')}"
[[ "$endpoint" == unix:///* ]] || { echo 'A local Docker socket is required' >&2; exit 1; }
export DOCKER_HOST="$endpoint"
unset DOCKER_CONTEXT
run="$(python3 -c 'import uuid; print(uuid.uuid4().hex[:12])')"
cluster="sr-proof-$run"
work="$(mktemp -d "$PWD/.enterprise-kind.XXXXXXXX")"
export KUBECONFIG="$work/kubeconfig"
export DOCKER_CONFIG="$work/docker-config"
mkdir "$DOCKER_CONFIG"
# 자격 증명은 격리하되 buildx 같은 CLI 플러그인은 그대로 쓴다.
if [ -d "$HOME/.docker/cli-plugins" ]; then ln -s "$HOME/.docker/cli-plugins" "$DOCKER_CONFIG/cli-plugins"; fi
# Optional private GHCR images must already be available locally; no user credentials are read.
created=false
builder_created=false
forward_pid=''
images=()
dependency_images=()
cleanup() {
  status=$?
  trap - EXIT INT TERM HUP
  failed=0
  if [ "$status" != 0 ]; then
    # 게시·resolve 단계 진단(토큰은 파일 인자로만 전달되어 이 로그에 없다).
    for log in forward publish resolve; do [ -f "$work/$log.log" ] && { echo "--- $log.log" >&2; tail -20 "$work/$log.log" >&2; }; done
  fi
  if [ "$status" != 0 ] && "$created"; then
    kubectl get pods -A -o wide >&2 || true
    # Logs can contain fixture tokens: redact synthetic values before printing bounded tails.
    kubectl logs -l app.kubernetes.io/instance=proof --all-containers --tail=30 --prefix 2>/dev/null |
      python3 -c 'import sys,re; print(re.sub(r"(sr_[A-Za-z0-9_-]+|[a-f0-9]{32,})", "[REDACTED]", sys.stdin.read()[-8000:]))' >&2 || true
  fi
  if [ -n "$forward_pid" ]; then kill "$forward_pid" 2>/dev/null || true; wait "$forward_pid" 2>/dev/null || true; fi
  if "$created"; then
    kind delete cluster --name "$cluster" || failed=1
    if kind get clusters 2>/dev/null | python3 -c 'import sys; sys.exit(0 if sys.argv[1] in sys.stdin.read().splitlines() else 1)' "$cluster"; then failed=1; fi
  fi
  if "$builder_created"; then docker buildx rm --force "$cluster" || failed=1; fi
  for image in "${images[@]}"; do
    if docker image inspect "$image" >/dev/null 2>&1; then
      owner="$(docker image inspect --format '{{index .Config.Labels "io.swiftregistry.proof"}}' "$image")"
      if [ "$owner" = "$run" ]; then docker image rm "$image" || failed=1; else failed=1; fi
      if docker image inspect "$image" >/dev/null 2>&1; then failed=1; fi
    fi
  done
  for entry in "${dependency_images[@]}"; do
    image="${entry%=*}"; expected="${entry##*=}"
    if docker image inspect "$image" >/dev/null 2>&1; then
      actual="$(docker image inspect --format '{{.Id}}' "$image")"
      if [ "$actual" = "$expected" ]; then docker image rm "$image" || failed=1; else failed=1; fi
      if docker image inspect "$image" >/dev/null 2>&1; then failed=1; fi
    fi
  done
  rm -rf "$work"
  test "$failed" = 0 || { echo 'Owned resource cleanup failed' >&2; status=1; }
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
# Unique cluster name is checked before creation; never delete an existing named cluster.
if kind get clusters 2>/dev/null | python3 -c 'import sys; sys.exit(0 if sys.argv[1] in sys.stdin.read().splitlines() else 1)' "$cluster"; then exit 1; fi
created=true
kind create cluster --name "$cluster" --kubeconfig "$KUBECONFIG" --wait 180s
# Runtime-only synthetic certificate. API image trusts this CA; host trust stores are untouched.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -sha256 \
  -subj '/CN=Enterprise kind proof' -addext 'subjectAltName=DNS:artifact.proof.test,IP:127.0.0.1' \
  -addext 'basicConstraints=critical,CA:TRUE' -keyout "$work/tls.key" -out "$work/tls.crt" 2>/dev/null
cat infra/docker/server.Dockerfile > "$work/server.Dockerfile"
cat >> "$work/server.Dockerfile" <<DOCKERFILE
USER root
COPY ${work#"$PWD/"}/tls.crt /usr/local/share/ca-certificates/enterprise-proof.crt
RUN update-ca-certificates
USER app
DOCKERFILE
docker buildx create --name "$cluster" --driver docker-container \
  --driver-opt image=moby/buildkit@sha256:cec9f139f45e93c5c69c60f8b07cfad9f43f4ef6b6a6cd917527fea5ff2e3dea \
  --driver-opt memory=6g --driver-opt cpu-period=100000 --driver-opt cpu-quota=200000
builder_created=true
# The fixture directory is in the context so only its public certificate can be copied.
# Private key is excluded by the temporary Dockerfile-specific ignore file.
cat .dockerignore > "$work/server.Dockerfile.dockerignore"
printf '\n.enterprise-kind.*/**\n!%s/\n!%s/tls.crt\n' "${work#"$PWD/"}" "${work#"$PWD/"}" >> "$work/server.Dockerfile.dockerignore"
for component in server web; do
  image="swiftregistry-proof-$component:$run"
  images+=("$image")
  recipe="infra/docker/$component.Dockerfile"
  args=()
  if [ "$component" = server ]; then recipe="$work/server.Dockerfile"; else
    recipe="$work/web.Dockerfile"
    cp infra/docker/web.Dockerfile "$recipe"
    cat .dockerignore > "$recipe.dockerignore"
    printf '\n.enterprise-kind.*\n' >> "$recipe.dockerignore"
    args+=(--build-arg API_INTERNAL_URL=http://sr-api:8080
      --build-arg NEXT_PUBLIC_APP_BASE_URL=https://app.proof.test
      --build-arg NEXT_PUBLIC_PUBLIC_BASE_URL=https://public.proof.test
      --build-arg NEXT_PUBLIC_REGISTRY_BASE_URL=https://127.0.0.1:18443)
  fi
  docker buildx build --builder "$cluster" --load --label "io.swiftregistry.proof=$run" \
    -f "$recipe" "${args[@]}" -t "$image" .
  kind load docker-image --name "$cluster" "$image"
  # Docker config IDs are not manifest digests. Read containerd's imported manifest digest.
  digest="$(docker exec "$cluster-control-plane" ctr -n k8s.io images ls | awk -v image="docker.io/library/$image" '$1 == image {print $3}')"
  [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]]
  reference="docker.io/library/swiftregistry-proof-$component@$digest"
  docker exec "$cluster-control-plane" ctr -n k8s.io images tag "docker.io/library/$image" "$reference"
  printf '%s' "$reference" > "$work/$component-image"
done
# Load chart pins from local Docker storage (especially the private MinIO mirror).
python3 - <<'PY' > "$work/chart-images"
import re
from pathlib import Path
for line in Path('infra/helm/swift-registry/values.yaml').read_text().splitlines():
    match = re.match(r'  (postgresql|redis|minio|mc|gateway): (\S+@sha256:[a-f0-9]{64})$', line)
    if match: print(match[1], match[2])
PY
while read -r component image; do
  original_id="$(docker image inspect --format '{{.Id}}' "$image")" # No credential reads or implicit pulls.
  alias="swiftregistry-proof-dep-$component:$run"
  if docker image inspect "$alias" >/dev/null 2>&1; then exit 1; fi
  dependency_images+=("$alias=$original_id")
  docker tag "$image" "$alias"
  # Docker Desktop의 containerd 저장소는 현재 플랫폼 데이터만 가진다. kind load(--all-platforms) 대신 현재 플랫폼만 내보낸다.
  # 현재 플랫폼이 없는 단일 플랫폼 이미지(예: amd64 전용 미러)는 플랫폼을 지정하지 않고 내보낸다.
  platform="linux/$(docker version --format '{{.Server.Arch}}')"
  if docker image inspect --platform "$platform" "$alias" >/dev/null 2>&1; then save=(docker save --platform "$platform" "$alias"); else save=(docker save "$alias"); fi
  "${save[@]}" | docker exec --privileged -i "$cluster-control-plane" ctr --namespace=k8s.io images import --digests --snapshotter=overlayfs -
  digest="$(docker exec "$cluster-control-plane" ctr -n k8s.io images ls | awk -v image="docker.io/library/$alias" '$1 == image {print $3}')"
  [[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]]
  reference="docker.io/library/swiftregistry-proof-dep-$component@$digest"
  docker exec "$cluster-control-plane" ctr -n k8s.io images tag "docker.io/library/$alias" "$reference"
  printf '%s %s\n' "$component" "$reference" >> "$work/dependency-references"
done < "$work/chart-images"
# Fresh synthetic credentials, supplied only through files in the private temporary directory.
export PROOF_WORK="$work"
python3 - <<'PY'
import os, secrets, json
from pathlib import Path
p=Path(os.environ['PROOF_WORK'])
values={'postgres_password':secrets.token_hex(24),'token_hash_pepper':secrets.token_hex(32),
        's3_access_key_id':secrets.token_hex(16),'s3_secret_access_key':secrets.token_hex(32),
        'minio_root_user':secrets.token_hex(16),'minio_root_password':secrets.token_hex(32),
        'redis_password':secrets.token_hex(24)}
values['database_url']='postgres://swiftregistry:'+values['postgres_password']+'@sr-postgres:5432/swiftregistry'
values['redis_url']='redis://:'+values['redis_password']+'@sr-redis:6379'
for k,v in values.items(): (p/k).write_text(v)
PY
secret_args=()
for key in database_url token_hash_pepper s3_access_key_id s3_secret_access_key postgres_password minio_root_user minio_root_password redis_url redis_password; do
  secret_args+=(--from-file="$key=$work/$key")
done
kubectl create secret generic proof-credentials "${secret_args[@]}"
kubectl create secret tls proof-tls --cert="$work/tls.crt" --key="$work/tls.key"
# TLS front sends the original Host and trusted X-Forwarded-Proto to the chart gateway.
cat > "$work/Caddyfile" <<'CADDY'
{
  admin off
}
https://:443 {
  tls /tls/tls.crt /tls/tls.key
  reverse_proxy sr-gateway:8081 {
    header_up Host {http.request.host}
    header_up X-Forwarded-Proto https
  }
}
CADDY
kubectl create configmap proof-front --from-file=Caddyfile="$work/Caddyfile"
front_image="$(awk '$1 == "gateway" {print $2}' "$work/dependency-references")"
cat > "$work/front.yaml" <<YAML
apiVersion: v1
kind: Service
metadata: {name: proof-front}
spec:
  selector: {app: proof-front}
  ports: [{port: 443, targetPort: 443}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: proof-front}
spec:
  replicas: 1
  selector: {matchLabels: {app: proof-front}}
  template:
    metadata: {labels: {app: proof-front}}
    spec:
      automountServiceAccountToken: false
      containers:
        - name: caddy
          image: $front_image
          ports: [{containerPort: 443}]
          volumeMounts:
            - {name: config, mountPath: /etc/caddy, readOnly: true}
            - {name: tls, mountPath: /tls, readOnly: true}
      volumes:
        - name: config
          configMap: {name: proof-front}
        - name: tls
          secret: {secretName: proof-tls}
YAML
kubectl apply -f "$work/front.yaml"
kubectl rollout status deployment/proof-front --timeout=180s
front_ip="$(kubectl get service proof-front -o jsonpath='{.spec.clusterIP}')"
front_pod_ip="$(kubectl get pod -l app=proof-front -o jsonpath='{.items[0].status.podIP}')"
# Only this new cluster's CoreDNS is modified; the cluster is deleted at exit.
kubectl -n kube-system get configmap coredns -o json > "$work/dns.json"
python3 - "$work/dns.json" "$front_ip" <<'PY'
import json,sys
from pathlib import Path
p=Path(sys.argv[1]);j=json.loads(p.read_text())
j['data']['Corefile']=j['data']['Corefile'].replace('.:53 {', '.:53 {\n    hosts {\n        '+sys.argv[2]+' artifact.proof.test\n        fallthrough\n    }',1)
p.write_text(json.dumps(j))
PY
kubectl apply -f "$work/dns.json"
kubectl -n kube-system rollout restart deployment coredns
# Proof-only post-renderer changes the advertised loopback URL, keeping production chart defaults strict.
cat > "$work/render.py" <<'PY'
#!/usr/bin/env python3
import sys
print(sys.stdin.read().replace('https://registry.proof.test', 'https://127.0.0.1:18443').replace('registry.proof.test', '127.0.0.1'), end='')
PY
chmod 700 "$work/render.py"
# Helm 4는 post-renderer를 플러그인 이름으로만 받는다. 공백 없는 임시 경로에 플러그인을 만든다.
plugins="$(mktemp -d "${TMPDIR:-/tmp}/sr-proof-helm.XXXXXX")"
mkdir "$plugins/proof-render"
cp "$work/render.py" "$plugins/proof-render/render.py"
cat > "$plugins/proof-render/plugin.yaml" <<YAML
apiVersion: v1
name: proof-render
version: 0.1.0
type: postrenderer/v1
runtime: subprocess
runtimeConfig:
  platformCommand:
    - command: "$plugins/proof-render/render.py"
YAML
export HELM_PLUGINS="$plugins"
cat > "$work/values.yaml" <<YAML
fullnameOverride: sr
registryHost: registry.proof.test
artifactHost: artifact.proof.test
existingSecret: proof-credentials
images:
  server: $(cat "$work/server-image")
$(awk '{printf "  %s: %s\n", $1, $2}' "$work/dependency-references")
migration: {enabled: true, runID: "$run"}
objectStorage:
  bootstrap: {enabled: true}
gateway:
  trustedProxyCIDRs: ["$front_pod_ip/32"]
api: {trustForwardedFor: true}
web:
  enabled: false
  image: $(cat "$work/web-image")
  appHost: app.proof.test
  apiInternalURL: http://sr-api:8080
YAML
# Bootstrap dependencies, then migration, then API/worker/web. No migration/DB startup race.
helm install proof infra/helm/swift-registry -f "$work/values.yaml" --set migration.enabled=false --set objectStorage.bootstrap.enabled=false --post-renderer proof-render
for component in postgres redis minio; do kubectl rollout status "statefulset/sr-$component" --timeout=240s; done
helm upgrade proof infra/helm/swift-registry -f "$work/values.yaml" --post-renderer proof-render
kubectl wait --for=condition=complete "job/sr-migrate-$run" "job/sr-minio-init-$run" --timeout=240s
helm upgrade proof infra/helm/swift-registry -f "$work/values.yaml" --set workloads.enabled=true --set web.enabled=true --post-renderer proof-render
for component in api worker web; do kubectl rollout status "deployment/sr-$component" --timeout=300s; done
# Fixture DB belongs only to this cluster. Hash format matches TokenHasher; no plaintext token persists in DB.
python3 - <<'PY'
import os,secrets,hashlib,uuid
from pathlib import Path
p=Path(os.environ['PROOF_WORK']); token='sr_'+secrets.token_urlsafe(32)
(p/'token').write_text(token)
h=hashlib.sha256((token+(p/'token_hash_pepper').read_text()).encode()).hexdigest()
o=str(uuid.uuid4()); t=str(uuid.uuid4())
(p/'fixture.sql').write_text(f"INSERT INTO organizations (id,name,slug) VALUES ('{o}','Kind proof','kind-proof');\nINSERT INTO tokens (id,organization_id,name,token_hash,scopes) VALUES ('{t}','{o}','kind-proof','{h}','package:read,package:publish');\n")
PY
kubectl exec -i sr-postgres-0 -- psql -U swiftregistry -d swiftregistry -v ON_ERROR_STOP=1 < "$work/fixture.sql"
kubectl port-forward --address 127.0.0.1 service/proof-front 18443:443 > "$work/forward.log" 2>&1 &
forward_pid=$!
# Fresh isolated SwiftPM config/cache/security; no global config, keychain, or trust edits.
mkdir -p "$work/package/Sources/MyPackage" "$work/consumer/Sources/Consumer" "$work/config" "$work/cache" "$work/security"
cat > "$work/package/Package.swift" <<'SWIFT'
// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "MyPackage", products: [.library(name: "MyPackage", targets: ["MyPackage"])], targets: [.target(name: "MyPackage")])
SWIFT
printf 'public let answer = 42\n' > "$work/package/Sources/MyPackage/MyPackage.swift"
cat > "$work/consumer/Package.swift" <<'SWIFT'
// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "Consumer", dependencies: [.package(id: "fixture.MyPackage", exact: "1.0.0")], targets: [.executableTarget(name: "Consumer", dependencies: [.product(name: "MyPackage", package: "fixture.mypackage")])])
SWIFT
printf 'import MyPackage\n' > "$work/consumer/Sources/Consumer/main.swift"
python3 - <<'PY'
import os,json
from pathlib import Path
p=Path(os.environ['PROOF_WORK'])
(p/'config/registries.json').write_text(json.dumps({'version':1,'registries':{'fixture':{'url':'https://127.0.0.1:18443'}},'authentication':{'127.0.0.1:18443':{'type':'token'}},'security':{'packageOverrides':{'fixture.mypackage':{'signing':{'onUnsigned':'warn'}}}}}))
(p/'fixture.netrc').write_text('machine 127.0.0.1 login token password '+(p/'token').read_text()+'\n')
PY
# Linux SwiftPM uses this process-local CA bundle; never disable TLS verification.
export SSL_CERT_FILE="$work/tls.crt" CURL_CA_BUNDLE="$work/tls.crt"
for attempt in {1..30}; do
  if curl --fail --silent --cacert "$work/tls.crt" https://127.0.0.1:18443/healthz >/dev/null; then break; fi
  kill -0 "$forward_pid"
  sleep 1
done
swift package-registry --package-path "$work/package" --netrc-file "$work/fixture.netrc" \
  --config-path "$work/config" --security-path "$work/security" --cache-path "$work/cache" \
  publish fixture.MyPackage 1.0.0 --url https://127.0.0.1:18443 > "$work/publish.log" 2>&1
swift package --package-path "$work/consumer" --netrc-file "$work/fixture.netrc" \
  --config-path "$work/config" --security-path "$work/security" --cache-path "$work/cache" \
  resolve > "$work/resolve.log" 2>&1
python3 - "$work/consumer/Package.resolved" <<'PY'
import json,sys
pins=json.load(open(sys.argv[1]))['pins']
assert len(pins)==1 and pins[0]['identity'].lower()=='fixture.mypackage'
assert pins[0]['kind']=='registry' and pins[0]['state']['version']=='1.0.0'
PY
printf '%s\n' 'api/worker/web Ready; actual private publish and registry resolve succeeded. Cleanup follows.'
