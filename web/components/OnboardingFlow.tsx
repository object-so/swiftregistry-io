"use client";

import { useEffect, useRef, useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import type { OrgMembership, OrgPackage, Scope } from "@/lib/api/orgs";
import type { TokenMetadata } from "@/lib/api/tokens";
import { ApiError, createManagementClient, unwrap } from "@/lib/api/client";
import { Button } from "./Button";
import { Card } from "./Card";
import { CodeBlock } from "./CodeBlock";
import { NewOrgForm } from "./NewOrgForm";
import { PackageBootstrapForm } from "./PackageBootstrapForm";
import { TokenManager } from "./TokenManager";
import { useOrganizationDraft } from "./OrganizationDraft";

type Organization = Pick<OrgMembership, "id" | "name" | "slug">;
type Workspace = { organization: Organization; scopes: Scope[]; tokens: TokenMetadata[]; packages: OrgPackage[] };
type Step = "welcome" | "scope" | "organization" | "publish";

export function OnboardingFlow({ locale, organizations }: { locale: string; organizations: OrgMembership[] }) {
  const t = getDictionary(locale);
  const o = t.onboarding;
  const c = t.dash.create;
  const router = useRouter();
  const [step, setStep] = useState<Step>("welcome");
  const [goal, setGoal] = useState("private");
  const [scope, setScope] = useState("");
  const [workspace, setWorkspace] = useState<Workspace | null>(null);
  const [selected, setSelected] = useState<Organization | null>(null);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState("");
  useOrganizationDraft(pending || (!workspace && Boolean(scope)));
  const heading = useRef<HTMLHeadingElement>(null);
  const loading = useRef(false);
  const title = { welcome: o.onbWelcomeTitle, scope: o.scopeTitle, organization: o.orgTitle, publish: o.pubTitle }[step];
  const sub = { welcome: o.onbWelcomeSub, scope: o.scopeSub, organization: o.orgSub, publish: o.pubSub }[step];
  useEffect(() => { heading.current?.focus(); }, [step]);

  async function load(organization: Organization) {
    if (loading.current) return;
    loading.current = true;
    setPending(true);
    setError("");
    setSelected(organization);
    // The organization may already exist even if its create response was lost.
    setStep("publish");
    try {
      const client = createManagementClient(locale);
      const params = { path: { id: organization.id } };
      const [scopes, tokens, packages] = await Promise.all([
        unwrap(client.GET("/api/orgs/{id}/scopes", { params })),
        unwrap(client.GET("/api/orgs/{id}/tokens", { params })),
        unwrap(client.GET("/api/orgs/{id}/packages", { params })),
      ]);
      setWorkspace({ organization, scopes, tokens, packages });
    } catch (err) {
      setWorkspace(null);
      if (err instanceof ApiError && err.status === 401) {
        router.push(`/${locale}/login`);
        router.refresh();
      } else setError(t.tokens.errServer);
    } finally {
      loading.current = false;
      setPending(false);
    }
  }

  async function refreshPackages() {
    if (!workspace || loading.current) return;
    loading.current = true;
    setPending(true);
    setError("");
    try {
      const packages = await unwrap(createManagementClient(locale).GET("/api/orgs/{id}/packages", {
        params: { path: { id: workspace.organization.id } },
      }));
      setWorkspace({ ...workspace, packages });
    } catch (err) {
      if (err instanceof ApiError && err.status === 401) {
        router.push(`/${locale}/login`);
        router.refresh();
      } else setError(t.tokens.errServer);
    } finally {
      loading.current = false;
      setPending(false);
    }
  }

  function continueGoal() {
    if (goal === "cache" || goal === "ci") router.push(`/${locale}/docs/${goal === "cache" ? "quickstart" : "ci"}`);
    else setStep("scope");
  }

  const codeLabels = { copyLabel: t.codeBlock.copy, copiedLabel: t.codeBlock.copied, failedLabel: t.codeBlock.failed, regionLabel: t.codeBlock.region };
  const stepNames = o.progressSteps;
  const index = ["welcome", "scope", "organization", "publish"].indexOf(step);

  return (
    <main className={`mx-auto px-6 pt-12 pb-20 ${step === "welcome" ? "max-w-[760px]" : "max-w-[680px]"}`}>
      <ol className="mb-8 flex max-w-[600px] items-center text-xs text-ink-2">
        {stepNames.map((name, n) => <li key={name} aria-current={index === n ? "step" : undefined} className={`flex min-w-0 items-center gap-2 ${n < stepNames.length - 1 ? "flex-1" : ""}`}>
          <span className={`inline-grid size-[26px] shrink-0 place-items-center rounded-full border font-mono ${index === n ? "border-accent bg-accent font-bold text-on-accent" : "border-line"}`}>{n + 1}</span>
          <span className={`whitespace-nowrap ${index === n ? "font-bold text-ink" : "max-sm:sr-only"}`}>{name}</span>
          {n < stepNames.length - 1 && <span aria-hidden="true" className="mx-2 h-px min-w-2 flex-1 bg-line" />}
        </li>)}
      </ol>
      <h1 ref={heading} tabIndex={-1} className={`font-extrabold text-ink focus:outline-none ${step === "welcome" || step === "scope" ? "text-[30px] tracking-[-0.03em]" : "text-[28px] tracking-[-0.035em]"}`}>{title}</h1>
      <p className="mt-2.5 text-[15px] leading-[1.6] text-ink-2">{sub}</p>
      {error && <p role="alert" className="mt-4 text-sm text-error">{error}</p>}

      {step === "welcome" && <>
        <fieldset className="mt-7 flex flex-col gap-2.5">
          <legend className="sr-only">{o.onbWelcomeTitle}</legend>
          {o.goals.map((item) => <label key={item.id} className={`flex cursor-pointer items-center gap-4 rounded-[13px] border px-5 py-[18px] ${goal === item.id ? "border-accent bg-accent/10" : "border-line bg-surface"}`}>
            <input type="radio" name="goal" value={item.id} checked={goal === item.id} disabled={item.id === "import"} onChange={() => setGoal(item.id)} className="size-[22px] shrink-0 accent-accent" />
            <span className="min-w-0"><span className="block text-[15.5px] font-bold text-ink">{item.title}</span><span className="mt-1 block text-[13.5px] leading-relaxed text-ink-2">{item.id === "import" ? o.importPending : item.description}</span></span>
          </label>)}
        </fieldset>
        <div className="mt-7 flex items-center justify-between gap-4">
          <Link href={`/${locale}/dashboard`} className="text-sm text-ink-2 underline">{o.onbSkip}</Link>
          <Button onClick={continueGoal}>{o.onbContinue}</Button>
        </div>
        {organizations.some((org) => org.role === "owner") && <section className="mt-8 border-t border-line pt-6">
          <h2 className="text-sm font-bold text-ink">{o.resume}</h2>
          <div className="mt-3 flex flex-wrap gap-3">{organizations.filter((org) => org.role === "owner").map((org) =>
            <Button key={org.id} variant="secondary" disabled={pending} onClick={() => void load(org)}>{org.name} ({org.slug})</Button>)}
          </div>
        </section>}
      </>}

      {step === "scope" && <form className="mt-7" onSubmit={(event) => {
        event.preventDefault();
        if (!/^[a-z0-9](?:-?[a-z0-9])*$/.test(scope) || scope.length > 39) { setError(c.errSlug); return; }
        setError(""); setStep("organization");
      }}>
        <Card>
          <label htmlFor="onboarding-scope" className="text-sm font-bold text-ink">{o.scopeNameLabel}</label>
          <input id="onboarding-scope" value={scope} onChange={(event) => setScope(event.target.value)} aria-describedby="scope-pending" className="mt-2 block w-full rounded-lg border border-line bg-surface px-4 py-3 font-mono text-ink focus:outline-2 focus:outline-accent" />
          <p id="scope-pending" className="mt-3 text-xs text-ink-2">{o.scopePending}</p>
          <p className="mt-5 text-xs text-ink-2">{o.scopePreviewLabel}</p>
          <p className="mt-2 break-all rounded-lg border border-dashed border-line p-3 font-mono text-sm text-ink">{scope || "myscope"}.design-system</p>
          {/* Scope has no visibility field; do not collect an input the API cannot persist. */}
        </Card>
        <div className="mt-6 flex justify-between"><Button variant="ghost" onClick={() => { setError(""); setStep("welcome"); }}>{o.onbBack}</Button><Button type="submit">{o.onbContinue}</Button></div>
      </form>}

      {step === "organization" && <div className="mt-7">
        {/* Company size and region have no fields in CreateOrgRequest. */}
        <NewOrgForm locale={locale} initialSlug={scope} onCreated={(organization) => void load(organization)} labels={{
          ...c, copy: t.codeBlock.copy, copied: t.codeBlock.copied, failed: t.codeBlock.failed, region: t.codeBlock.region,
          backHref: "onboarding", backLabel: o.onbBack,
        }} />
      </div>}

      {step === "publish" && <div className="mt-7 flex flex-col gap-6" aria-busy={pending}>
        {selected && <p className="text-sm font-bold text-ink">{selected.name} ({selected.slug})</p>}
        {!workspace && selected && <Button disabled={pending} onClick={() => void load(selected)}>{o.check}</Button>}
        {workspace && <>
          {workspace.packages.length === 0 && <section id="prepare-package" className="scroll-mt-24">
            <PackageBootstrapForm key={workspace.organization.id} locale={locale} orgId={workspace.organization.id} initialScope={workspace.scopes[0]?.name ?? workspace.organization.slug} owner onCreated={() => void refreshPackages()} />
          </section>}
          <TokenManager preparePackageHref="#prepare-package" key={workspace.organization.id} locale={locale} orgId={workspace.organization.id} initial={workspace.tokens} initialPackages={workspace.packages} labels={{
            ...t.tokens, copy: t.codeBlock.copy, copied: t.codeBlock.copied, failed: t.codeBlock.failed, region: t.codeBlock.region,
          }} />
          {workspace.packages.length ? workspace.packages.map((pkg) => <section key={pkg.id}>
            <h2 className="mb-3 text-sm font-bold text-ink">{pkg.scope}.{pkg.name}</h2>
            <CodeBlock code={`swift package-registry login "<REGISTRY_URL>" --token "$TOKEN"\nswift package-registry publish ${pkg.scope}.${pkg.name} 1.0.0 --url "<REGISTRY_URL>"`} language="bash" {...codeLabels} />
          </section>) : <p className="text-sm text-ink-2">{c.noScopeBody}</p>}
          <section>
            <h2 className="text-sm font-bold text-ink">{o.registered}</h2>
            {workspace.packages.length ? <ul className="mt-3 space-y-2">{workspace.packages.map((pkg) =>
              <li key={`${pkg.scope}.${pkg.name}`} className="break-all font-mono text-sm text-ink">{pkg.scope}.{pkg.name}</li>)}</ul>
              : <p className="mt-3 text-sm text-ink-2">{o.noPackages}</p>}
            <Button className="mt-4" variant="secondary" disabled={pending} onClick={() => void refreshPackages()}>{o.check}</Button>
          </section>
        </>}
        <Link href={`/${locale}/dashboard${selected ? `?org=${encodeURIComponent(selected.id)}` : ""}`} className="text-sm font-semibold text-accent-ink underline">{t.dash.nav.home} →</Link>
      </div>}
    </main>
  );
}
