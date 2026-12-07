import { Ajv2020 } from "ajv/dist/2020.js";

/**
 * 도구가 밖에서 받아 오는 문서(레지스트리의 응답, CLI 의 보고서)의 모양. 받은 문서는 **쓰기 전에 통째로** 이 스키마로
 * 검증한다 — 빠진 필드를 기본값으로 메우면 «자원이 없는 릴리스»나 «충돌이 없는 분석»처럼 그럴듯한 결과를 지어내게 된다.
 * 모르는 필드는 허용하되(레지스트리·CLI 가 필드를 더할 수 있다) 결과에는 아는 필드만 옮긴다.
 */
const ajv = new Ajv2020({ strict: true });
const INSTANT = /^(\d{4})-(\d{2})-(\d{2})T([01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/i;
// URI 는 두 가지를 다 본다. 원문이 RFC 3986 의 글자만으로 되어 있는지(공백·백슬래시·깨진 퍼센트 인코딩은 URL 해석기가
// 고쳐서 받아 준다), 그리고 실제로 해석되는지(글자만 보면 `http://[` 같은 값이 통과한다).
const URI_TEXT = /^[A-Za-z][A-Za-z0-9+.-]*:(?:[A-Za-z0-9._~!$&'()*+,;=:@/?#[\]-]|%[0-9A-Fa-f]{2})*$/;
ajv.addFormat("uri", (value) => URI_TEXT.test(value) && URL.canParse(value));
// RFC 3339 의 시각. 자릿수만이 아니라 달력에 있는 날짜인지도 본다(2 월 31 일 같은 값을 받지 않는다).
// 윤초(`:60`)는 받지 않는다 — 서버는 발행 시각을 윤초로 내지 않고, 받으려면 실제 윤초였는지까지 확인해야 한다.
ajv.addFormat("date-time", (value) => {
  const [, year, month, day] = INSTANT.exec(value) ?? [];
  const date = new Date(Date.UTC(Number(year), Number(month) - 1, Number(day)));
  return year !== undefined && date.getUTCFullYear() === Number(year) && date.getUTCMonth() === Number(month) - 1 && date.getUTCDate() === Number(day);
});
const text = { type: "string" } as const;

function shape<T>(schema: object): (value: unknown, message: string) => T {
  const valid = ajv.compile(schema);
  return (value, message) => {
    if (!valid(value)) throw new Error(message);
    return value as T;
  };
}

/** SemVer 2.0.0(semver.org 의 정규식). 레지스트리도 버전을 SemVer 로 파싱한다. */
export const SEMVER =
  /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-((?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*)(?:\.(?:0|[1-9]\d*|\d*[a-zA-Z-][0-9a-zA-Z-]*))*))?(?:\+([0-9a-zA-Z-]+(?:\.[0-9a-zA-Z-]+)*))?$/;

// 아래 두 개는 contracts/openapi/registry-read-v1.yaml 의 ReleaseList·ReleaseMetadata 를 **제약까지 그대로** 옮긴 것이다
// (필수 필드, 체크섬·서명·시각의 형식, problem 의 필수 필드). 명세가 바뀌면 여기도 함께 바꾼다.
const uri = { type: "string", format: "uri" } as const;
const dateTime = { type: "string", format: "date-time" } as const;
const inlineProblem = {
  type: "object",
  required: ["status", "title"],
  properties: { status: { type: "integer" }, title: text, detail: text },
} as const;
export const releaseList = shape<{ releases: Record<string, { url?: string; problem?: object }>; metadata?: { id?: string } }>({
  type: "object",
  required: ["releases"],
  properties: {
    releases: {
      type: "object",
      propertyNames: { pattern: SEMVER.source },
      additionalProperties: { type: "object", properties: { url: uri, problem: inlineProblem } },
    },
    metadata: { type: "object", properties: { id: text } },
  },
});

export const releaseMetadata = shape<{
  id: string;
  version: string;
  publishedAt?: string;
  supplyChain?: {
    publishAuthorization?: "registryToken" | "serviceAccount" | "trustedPublisher";
    provenanceVerified: boolean;
    sbomLinked: boolean;
    policyEvaluation?: {
      decision: "allow" | "observe" | "warn";
      evaluatedAt: string;
      osvCoverage?: "complete" | "missing" | "mismatched" | "stale" | "incomplete" | "unavailable";
    };
  };
  resources: { name: string; type: string; checksum: string; signing?: object }[];
}>({
  type: "object",
  required: ["id", "version", "resources", "metadata"],
  properties: {
    id: text,
    version: { type: "string", pattern: SEMVER.source },
    publishedAt: dateTime,
    supplyChain: {
      type: "object",
      required: ["provenanceVerified", "sbomLinked"],
      properties: {
        publishAuthorization: { enum: ["registryToken", "serviceAccount", "trustedPublisher"] },
        provenanceVerified: { type: "boolean" },
        sbomLinked: { type: "boolean" },
        policyEvaluation: {
          type: "object",
          required: ["decision", "evaluatedAt"],
          properties: {
            decision: { enum: ["allow", "observe", "warn"] },
            evaluatedAt: dateTime,
            osvCoverage: { enum: ["complete", "missing", "mismatched", "stale", "incomplete", "unavailable"] },
          },
        },
      },
    },
    metadata: { type: "object" },
    resources: {
      type: "array",
      items: {
        type: "object",
        required: ["name", "type", "checksum"],
        properties: { name: text, type: text, checksum: { type: "string", pattern: "^[0-9a-f]{64}$" }, 
          // 서명 정보는 계약대로여야 한다(base64 서명과 `cms-1.0.0` 형식) — 빈 객체나 모르는 형식을 «서명됨»으로 읽지 않는다.
          signing: {
            type: "object",
            required: ["signatureBase64Encoded", "signatureFormat"],
            properties: {
              signatureBase64Encoded: { type: "string", pattern: "^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$", minLength: 4 },
              signatureFormat: { const: "cms-1.0.0" },
            },
          },
        },
      },
    },
  },
});

/** CLI 가 쓰는 심각도 표시(RegistryCore 의 DiagnosticSeverity). 모르는 표시가 오면 판정을 추측하지 않고 실패한다. */
export const ERROR = "오류";
const severity = { enum: ["OK", "경고", ERROR] } as const;

/** `swiftregistry analyze --json` 의 보고서. */
export const analyzeReport = shape<{
  passed: boolean;
  pinCount: number;
  findings: { severity: string; package: string; summary: string; recommendation?: string }[];
  notices: string[];
}>({
  type: "object",
  required: ["passed", "pinCount", "findings", "notices"],
  properties: {
    passed: { type: "boolean" },
    pinCount: { type: "integer", minimum: 0 },
    findings: {
      type: "array",
      items: {
        type: "object",
        required: ["severity", "package", "summary"],
        properties: { severity, package: text, summary: text, recommendation: text },
      },
    },
    notices: { type: "array", items: text },
  },
});

const CERTIFICATE_FIELDS = ["subject", "issuer", "notBefore", "notAfter", "fingerprint", "decision"] as const;
export type CertificateReport = { [K in (typeof CERTIFICATE_FIELDS)[number]]?: string } & {
  file: string;
  decision: string;
  diagnostic: { severity: string; title: string; detail?: string };
};

/** `swiftregistry signing doctor --json` 의 보고서. */
export const signingReport = shape<{ certificates: CertificateReport[]; notice: string }>({
  type: "object",
  required: ["certificates", "notice"],
  properties: {
    notice: text,
    certificates: {
      type: "array",
      items: {
        type: "object",
        required: ["file", "decision", "diagnostic"],
        properties: {
          file: text,
          ...Object.fromEntries(CERTIFICATE_FIELDS.map((field) => [field, text])),
          diagnostic: { type: "object", required: ["severity", "title"], properties: { severity, title: text, detail: text } },
        },
      },
    },
  },
});

/** 값이 있는 필드만 옮긴다. */
export const pick = <T extends object, K extends keyof T>(source: T, keys: readonly K[]): Pick<T, K> =>
  Object.fromEntries(keys.filter((key) => source[key] !== undefined).map((key) => [key, source[key]])) as Pick<T, K>;

export const certificateFields = CERTIFICATE_FIELDS;
