"use client";
import { Select } from "./Select";

import { useState } from "react";
import type { Dictionary } from "@/lib/i18n";
import type { components } from "@/lib/api/management";
import { createManagementClient } from "@/lib/api/client";
import { Button } from "./Button";
import { Card } from "./Card";
import { CodeBlock } from "./CodeBlock";
import { useOrganizationDraft } from "./OrganizationDraft";

type Input = components["schemas"]["IntegrationSnippetRequest"];
type Result = components["schemas"]["IntegrationSnippetResponse"];
const platforms: Input["platform"][] = [
  "gitHubActions",
  "ghes",
  "jenkins",
  "gitLabCI",
  "bitrise",
  "fastlane",
  "xcodeCloud",
];
const inputClass =
  "w-full rounded-lg border border-line bg-surface px-3 py-2 text-sm text-ink focus-visible:outline-2 focus-visible:outline-accent";

/// 서버의 원문은 한국어다. 이 로케일에 번역이 있으면 그것을 쓰고 `{이름}` 자리에 서버가 준 값을 넣는다.
function caveatText(
  translations: Record<string, string>,
  caveat: Result["snippets"][number]["caveats"][number],
): string {
  const template = translations[caveat.code];
  return template === undefined
    ? caveat.message
    : template.replace(/\{(\w+)\}/g, (whole, name: string) => caveat.parameters[name] ?? whole);
}

function highlightLine(line: string): string {
  return /swiftregistry\s+mirror\s+check.*--deny-public-host|SWIFTPM_REGISTRY_TOKEN|SWIFTPM_NETRC_DATA|sign|certificate|--key|private[-_ ]?key|KEY[-_]PATH/i.test(
    line,
  )
    ? "bg-accent/10 text-accent-ink font-semibold"
    : "";
}

export function IntegrationSnippetManager({
  locale,
  labels: t,
  copyLabels,
}: {
  locale: string;
  labels: Dictionary["integrationSnippets"];
  copyLabels: Dictionary["codeBlock"];
}) {
  const [platform, setPlatform] = useState<Input["platform"]>("gitHubActions");
  const [authMode, setAuthMode] = useState<Input["authMode"]>("registryToken");
  const [verificationEnabled, setVerificationEnabled] = useState(false);
  const [result, setResult] = useState<Result | null>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  const [draft, setDraft] = useState(false);
  useOrganizationDraft(draft || pending);

  async function generate(event: React.FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const fields = new FormData(event.currentTarget);
    const optional = (name: string) => String(fields.get(name) ?? "") || undefined;
    const body: Input = {
      platform,
      authMode,
      registryURL: String(fields.get("registryURL") ?? ""),
      scope: optional("scope"),
      // Xcode Cloud 의 스크립트는 프로젝트 옆에서 돌고 패키지 경로를 쓰지 않는다.
      packagePath: platform === "xcodeCloud" ? undefined : optional("packagePath"),
      xcodeProjectPath: platform === "xcodeCloud" ? optional("xcodeProjectPath") : undefined,
      signing: {
        certificatePath: optional("certificatePath"),
        keyPath: optional("keyPath"),
        verificationEnabled,
      },
    };
    setResult(null);
    setError("");
    setPending(true);
    try {
      const {
        data,
        error: problem,
        response,
      } = await createManagementClient(locale).POST("/api/integrations/snippets", { body });
      if (response.status === 401) {
        window.location.assign(`/${locale}/login`);
      }
      if (response.ok && data) {
        setResult(data);
        setDraft(false);
      } else {
        // 422 의 `type` 마지막 마디가 틀린 입력의 식별자다. 모르는 식별자면 일반 문구를 보여 준다.
        const field = response.status === 422 ? problem?.type?.split(":").pop() : undefined;
        setError((field && (t.invalid as Record<string, string>)[field]) || t.error);
      }
    } catch {
      setError(t.error);
    } finally {
      setPending(false);
    }
  }

  return (
    <div className="mt-8 space-y-6">
      <Card>
        <h2 className="mb-4 text-md font-bold text-ink">{t.options}</h2>
        <form onSubmit={generate} noValidate onChange={() => { setResult(null); setDraft(true); }}>
          <fieldset disabled={pending} className="grid gap-4 sm:grid-cols-2">
            <label className="block text-sm text-ink-2">
              {t.platform}
              <Select locale={locale} label={t.platform} className={inputClass} value={platform} disabled={pending}
                onValueChange={value => {
                  const next = value as Input["platform"];
                  setPlatform(next);
                  setDraft(true);
                  setResult(null);
                  if (next === "xcodeCloud") setVerificationEnabled(false);
                }}
                options={platforms.map(value => ({ value, label: t.platforms[value] }))} />
            </label>
            <label className="block text-sm text-ink-2">
              {t.authMode}
              <Select locale={locale} label={t.authMode} className={inputClass} value={authMode} disabled={pending}
                aria-describedby="snippet-secrets" onValueChange={value => { setAuthMode(value as Input["authMode"]); setResult(null); setDraft(true); }}
                options={[{ value: "registryToken", label: "SWIFTPM_REGISTRY_TOKEN" }, { value: "netrcData", label: "SWIFTPM_NETRC_DATA" }]} />
            </label>
            <p id="snippet-secrets" className="text-sm text-ink-2 sm:col-span-2">
              {t.secrets}
            </p>
            {(
              [
                "registryURL",
                "scope",
                platform === "xcodeCloud" ? "xcodeProjectPath" : "packagePath",
                "certificatePath",
                "keyPath",
              ] as const
            ).map((field) => (
              <label key={field} className="block text-sm text-ink-2">
                {t.fields[field]}
                <input name={field} className={inputClass} autoComplete="off" />
              </label>
            ))}
            <p className="text-sm text-ink-2 sm:col-span-2">{t.signingHint}</p>
            <div className="sm:col-span-2">
              <label className="flex items-center gap-2 text-sm text-ink">
                <input
                  type="checkbox"
                  checked={verificationEnabled}
                  disabled={platform === "xcodeCloud"}
                  aria-describedby={platform === "xcodeCloud" ? "snippet-xcode-reason" : undefined}
                  className="accent-accent"
                  onChange={(event) => setVerificationEnabled(event.target.checked)}
                />
                {t.verification}
              </label>
              {platform === "xcodeCloud" && (
                <p id="snippet-xcode-reason" className="mt-2 text-sm text-ink-2">
                  {t.xcodeReason}
                </p>
              )}
            </div>
            <Button type="submit" disabled={pending}>
              {pending ? t.loading : t.generate}
            </Button>
          </fieldset>
        </form>
        {pending && (
          <p role="status" className="mt-4 text-sm text-ink-2">
            {t.loading}
          </p>
        )}
        {error && (
          <p role="alert" className="mt-4 text-sm text-error">
            {error}
          </p>
        )}
      </Card>
      {result && (
        <section aria-label={t.preview} className="space-y-6">
          <h2 className="text-md font-bold text-ink">{t.preview}</h2>
          {result.snippets.map((snippet, index) => (
            <Card key={index}>
              <h3 className="mb-4 text-md font-bold text-ink">{snippet.fileName}</h3>
              <div className="grid items-start gap-5 xl:grid-cols-2">
                <CodeBlock
                  code={snippet.body}
                  language={snippet.format}
                  copyLabel={copyLabels.copy}
                  copiedLabel={copyLabels.copied}
                  failedLabel={copyLabels.failed}
                  regionLabel={snippet.fileName}
                  lineClassName={highlightLine}
                />
                <section
                  aria-label={`${t.caveats} (${snippet.fileName})`}
                  className="rounded-lg border border-line bg-surface p-4 text-sm leading-relaxed text-ink"
                >
                  <h4 className="mb-3 text-md font-bold">{t.caveats}</h4>
                  <ul className="list-disc space-y-3 pl-5">
                    {snippet.caveats.map((caveat, caveatIndex) => (
                      <li key={caveatIndex} className="whitespace-pre-wrap">
                        {caveatText(t.caveatMessages as Record<string, string>, caveat)}
                      </li>
                    ))}
                  </ul>
                </section>
              </div>
            </Card>
          ))}
        </section>
      )}
    </div>
  );
}
