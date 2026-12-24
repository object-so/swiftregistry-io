{{- define "swift-registry.fullname" -}}
{{- $name := default (printf "%s-%s" .Release.Name .Chart.Name) .Values.fullnameOverride -}}
{{- if or (gt (len $name) 32) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $name)) -}}
{{- fail "release/chart name must form a DNS label <=32 characters; set fullnameOverride explicitly" -}}
{{- end -}}
{{- $name -}}
{{- end -}}

{{- define "swift-registry.selectorLabels" -}}
app.kubernetes.io/name: {{ .Chart.Name | quote }}
app.kubernetes.io/instance: {{ .Release.Name | quote }}
{{- end -}}

{{- define "swift-registry.labels" -}}
{{ include "swift-registry.selectorLabels" . }}
app.kubernetes.io/managed-by: {{ .Release.Service | quote }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | quote }}
{{- end -}}

{{- define "swift-registry.secretName" -}}
{{- required "existingSecret must name a pre-created Secret; inline credentials are not generated" .Values.existingSecret -}}
{{- end -}}

{{- define "swift-registry.registryHost" -}}
{{- $host := required "registryHost must be the approved registry FQDN" .Values.registryHost -}}
{{- if or (gt (len $host) 253) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)+$" $host)) -}}
{{- fail "registryHost must be a lowercase FQDN without scheme, port or path" -}}
{{- end -}}
{{- $host -}}
{{- end -}}

{{- define "swift-registry.artifactHost" -}}
{{- $host := required "artifactHost is required for builtin storage downloads" .Values.artifactHost -}}
{{- if or (gt (len $host) 253) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?(\\.[a-z0-9]([-a-z0-9]*[a-z0-9])?)+$" $host)) -}}
{{- fail "artifactHost must be a lowercase FQDN without scheme, port or path" -}}
{{- end -}}
{{- if eq $host (include "swift-registry.registryHost" .) -}}
{{- fail "artifactHost must differ from registryHost" -}}
{{- end -}}
{{- $host -}}
{{- end -}}

{{- define "swift-registry.serverImage" -}}
{{- $image := required "images.server must be an approved prebuilt server image" .Values.images.server -}}
{{- if not (regexMatch "^[A-Za-z0-9][A-Za-z0-9._:/-]*@sha256:[a-f0-9]{64}$" $image) -}}
{{- fail "images.server must use an immutable repository@sha256:digest reference" -}}
{{- end -}}
{{- $image -}}
{{- end -}}

{{- define "swift-registry.downloadEndpoint" -}}
{{- if .Values.objectStorage.enabled -}}
{{- if or (not .Values.objectStorage.forcePathStyle) (eq .Values.objectStorage.bucket "minio") -}}
{{- fail "builtin downloads require forcePathStyle=true and an artifact bucket other than minio" -}}
{{- end -}}
{{- if .Values.objectStorage.downloadEndpoint -}}
{{- fail "objectStorage.downloadEndpoint is only supported for external storage" -}}
{{- end -}}
{{- printf "https://%s" (include "swift-registry.artifactHost" .) -}}
{{- else -}}
{{- $endpoint := .Values.objectStorage.downloadEndpoint -}}
{{- if not $endpoint -}}
{{- $backend := include "swift-registry.s3Endpoint" . -}}
{{- if hasPrefix "https://" $backend -}}{{- $endpoint = $backend -}}{{- end -}}
{{- end -}}
{{- if and .Values.workloads.enabled (not $endpoint) -}}
{{- fail "HTTP external storage requires an HTTPS downloadEndpoint before workloads are enabled" -}}
{{- end -}}
{{- if and $endpoint (not (regexMatch "^https://[A-Za-z0-9]([-A-Za-z0-9]*[A-Za-z0-9])?(\\.[A-Za-z0-9]([-A-Za-z0-9]*[A-Za-z0-9])?)*(:[0-9]+)?/?$" $endpoint)) -}}
{{- fail "downloadEndpoint must be an HTTPS origin without credentials, query or path" -}}
{{- end -}}
{{- if $endpoint -}}
{{- $authority := (urlParse $endpoint).host -}}
{{- if contains ":" $authority -}}
{{- $port := last (splitList ":" $authority) | int -}}
{{- if or (lt $port 1) (gt $port 65535) -}}{{- fail "download endpoint port must be 1..65535" -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $endpoint -}}
{{- end -}}
{{- end -}}

{{- define "swift-registry.downloadPort" -}}
{{- $host := (urlParse (include "swift-registry.downloadEndpoint" .)).host -}}
{{- $port := 443 -}}
{{- if contains ":" $host -}}{{- $port = (last (splitList ":" $host) | int) -}}{{- end -}}
{{- if or (lt $port 1) (gt $port 65535) -}}{{- fail "download endpoint port must be 1..65535" -}}{{- end -}}
{{- $port -}}
{{- end -}}

{{- define "swift-registry.s3Endpoint" -}}
{{- if .Values.objectStorage.enabled -}}
{{- printf "http://%s-minio:9000" (include "swift-registry.fullname" .) -}}
{{- else -}}
{{- $endpoint := required "objectStorage.externalEndpoint is required for external storage" .Values.objectStorage.externalEndpoint -}}
{{- if not (regexMatch "^https?://[A-Za-z0-9.-]+(:[0-9]+)?/?$" $endpoint) -}}
{{- fail "externalEndpoint must be an approved HTTP(S) host/port without credentials, query or path" -}}
{{- end -}}
{{- $endpoint -}}
{{- end -}}
{{- end -}}

{{- define "swift-registry.runID" -}}
{{- $id := required "migration.runID is required for bootstrap/migration jobs" .Values.migration.runID -}}
{{- if or (gt (len $id) 16) (not (regexMatch "^[a-z0-9]([-a-z0-9]*[a-z0-9])?$" $id)) -}}
{{- fail "migration.runID must be a unique DNS label <=16 characters" -}}
{{- end -}}
{{- $id -}}
{{- end -}}

{{- define "swift-registry.redisEnv" -}}
- name: REDIS_URL
  valueFrom:
    secretKeyRef:
      name: {{ include "swift-registry.secretName" . | quote }}
      key: {{ .Values.secretKeys.redisURL | quote }}
{{- end -}}

{{- define "swift-registry.appOrigin" -}}
{{- with .Values.web.appHost }}{{ printf "https://%s" . }}{{ end -}}
{{- end -}}

{{- /* Kept out of the shared ConfigMap: the migration Job must not require mail credentials. */ -}}
{{- define "swift-registry.mailEnv" -}}
{{- $mail := .Values.mail -}}
- {name: APP_ORIGIN, value: {{ include "swift-registry.appOrigin" . | quote }}}
- {name: MAIL_PROVIDER, value: {{ $mail.provider | quote }}}
{{- if ne $mail.provider "disabled" }}
{{- $_ := required "web.appHost is required when mail is enabled" .Values.web.appHost }}
- {name: MAIL_FROM, value: {{ required "mail.from is required when mail is enabled" $mail.from | quote }}}
{{- end }}
{{- if eq $mail.provider "smtp" }}
- {name: SMTP_HOST, value: {{ required "mail.smtp.host is required for smtp" $mail.smtp.host | quote }}}
- {name: SMTP_PORT, value: {{ $mail.smtp.port | quote }}}
- {name: SMTP_TLS, value: {{ $mail.smtp.tls | quote }}}
- {name: SMTP_USERNAME_FILE, value: /run/secrets/smtp_username}
- {name: SMTP_PASSWORD_FILE, value: /run/secrets/smtp_password}
{{- else if eq $mail.provider "ses" }}
- {name: SES_REGION, value: {{ $mail.sesRegion | quote }}}
- {name: SES_ACCESS_KEY_ID_FILE, value: /run/secrets/ses_access_key_id}
- {name: SES_SECRET_ACCESS_KEY_FILE, value: /run/secrets/ses_secret_access_key}
{{- end }}
{{- end -}}

{{- define "swift-registry.mailSecretItems" -}}
{{- if eq .Values.mail.provider "smtp" -}}
- {key: {{ .Values.secretKeys.smtpUsername | quote }}, path: smtp_username}
- {key: {{ .Values.secretKeys.smtpPassword | quote }}, path: smtp_password}
{{- else if eq .Values.mail.provider "ses" -}}
- {key: {{ .Values.secretKeys.sesAccessKeyID | quote }}, path: ses_access_key_id}
- {key: {{ .Values.secretKeys.sesSecretAccessKey | quote }}, path: ses_secret_access_key}
{{- end -}}
{{- end -}}

{{- define "swift-registry.serverSecretVolume" -}}
secret:
  secretName: {{ include "swift-registry.secretName" . | quote }}
  defaultMode: 0440
  items:
    - {key: {{ .Values.secretKeys.databaseURL | quote }}, path: database_url}
    - {key: {{ .Values.secretKeys.tokenHashPepper | quote }}, path: token_hash_pepper}
    - {key: {{ .Values.secretKeys.s3AccessKeyID | quote }}, path: s3_access_key_id}
    - {key: {{ .Values.secretKeys.s3SecretAccessKey | quote }}, path: s3_secret_access_key}
{{- end -}}

{{- define "swift-registry.trustedProxyCIDRs" -}}
{{- $cidrs := .Values.gateway.trustedProxyCIDRs -}}
{{- if and .Values.workloads.enabled (or (empty $cidrs) (not .Values.api.trustForwardedFor)) -}}
{{- fail "workloads require verified TLS-front trustedProxyCIDRs and api.trustForwardedFor=true" -}}
{{- end -}}
{{- range $cidrs -}}
{{- if not (regexMatch "^(((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])/([1-9]|[12][0-9]|3[0-2])|(([0-9A-Fa-f]{1,4}:){7}[0-9A-Fa-f]{1,4}|([0-9A-Fa-f]{1,4}:){1,7}:|([0-9A-Fa-f]{1,4}:){1,6}:[0-9A-Fa-f]{1,4}|([0-9A-Fa-f]{1,4}:){1,5}(:[0-9A-Fa-f]{1,4}){1,2}|([0-9A-Fa-f]{1,4}:){1,4}(:[0-9A-Fa-f]{1,4}){1,3}|([0-9A-Fa-f]{1,4}:){1,3}(:[0-9A-Fa-f]{1,4}){1,4}|([0-9A-Fa-f]{1,4}:){1,2}(:[0-9A-Fa-f]{1,4}){1,5}|[0-9A-Fa-f]{1,4}:((:[0-9A-Fa-f]{1,4}){1,6})|:((:[0-9A-Fa-f]{1,4}){1,7}|:))/([1-9]|[1-9][0-9]|1[01][0-9]|12[0-8]))$" .) -}}
{{- fail "trustedProxyCIDRs must contain explicit IPv4/IPv6 CIDRs; blanket /0 and named ranges are forbidden" -}}
{{- end -}}
{{- end -}}
{{- join " " $cidrs -}}
{{- end -}}

{{- define "swift-registry.apiEnvData" -}}
{{- $trusted := include "swift-registry.trustedProxyCIDRs" . -}}
SWIFTREGISTRY_ENV: production
REGISTRY_NO_OUTBOUND: {{ .Values.noOutbound | quote }}
BILLING_ENABLED: "false"
OSV_SCAN_ENABLED: "false"
HTTP_HOST: "0.0.0.0"
HTTP_PORT: "8080"
PASSKEY_EXISTING_RP_ID: {{ .Values.api.existingPasskeyRPID | quote }}
DATABASE_URL_FILE: /run/secrets/database_url
TOKEN_HASH_PEPPER_FILE: /run/secrets/token_hash_pepper
S3_ACCESS_KEY_ID_FILE: /run/secrets/s3_access_key_id
S3_SECRET_ACCESS_KEY_FILE: /run/secrets/s3_secret_access_key
S3_ENDPOINT: {{ include "swift-registry.s3Endpoint" . | quote }}
S3_DOWNLOAD_ENDPOINT: {{ include "swift-registry.downloadEndpoint" . | quote }}
S3_FORCE_PATH_STYLE: {{ .Values.objectStorage.forcePathStyle | quote }}
S3_REGION: {{ .Values.objectStorage.region | quote }}
S3_BUCKET_ARTIFACTS: {{ .Values.objectStorage.bucket | quote }}
REGISTRY_BASE_URL: {{ printf "https://%s" (include "swift-registry.registryHost" .) | quote }}
TRUST_X_FORWARDED_FOR: {{ .Values.api.trustForwardedFor | quote }}
PUBLISH_TOKEN: ""
PUBLISH_MAX_ARCHIVE_BYTES: {{ .Values.api.publishMaxArchiveBytes | quote }}
REGISTRY_RATE_LIMIT_ANONYMOUS: {{ .Values.api.rateLimitAnonymous | quote }}
REGISTRY_RATE_LIMIT_AUTHENTICATED: {{ .Values.api.rateLimitAuthenticated | quote }}
REGISTRY_RATE_LIMIT_WINDOW_SECONDS: {{ .Values.api.rateLimitWindowSeconds | quote }}
{{- end -}}

{{- define "swift-registry.apiConfigName" -}}
{{- printf "%s-api-config-%s" (include "swift-registry.fullname" .) (include "swift-registry.apiEnvData" . | sha256sum | trunc 16) -}}
{{- end -}}

{{- define "swift-registry.gatewayConfigName" -}}
{{- $config := required "files/Caddyfile is required" (.Files.Get "files/Caddyfile") -}}
{{- printf "%s-gw-config-%s" (include "swift-registry.fullname" .) ($config | sha256sum | trunc 16) -}}
{{- end -}}
