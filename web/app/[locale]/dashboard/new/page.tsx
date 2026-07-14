import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { DashboardShell } from "@/components/DashboardShell";
import { NewOrgForm } from "@/components/NewOrgForm";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return {
    title: `${t.dash.create.newTitle} — Swift Registry`,
    description: t.dash.create.newSub,
  };
}

export default async function NewOrgPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const c = t.dash.create;

  return (
    <DashboardShell locale={locale} dict={t} active="home">
      <h1 className="text-2xl font-extrabold tracking-tight text-ink">
        {c.newTitle}
      </h1>
      <p className="mt-2 text-sm text-ink-2">{c.newSub}</p>

      <div className="mt-6">
        <NewOrgForm
          locale={locale}
          labels={{
            orgName: c.orgName,
            slug: c.slug,
            slugHint: c.slugHint,
            claimScope: c.claimScope,
            claimScopeHint: c.claimScopeHint,
            submit: c.submit,
            cancel: c.cancel,
            errName: c.errName,
            errSlug: c.errSlug,
            errSlugLen: c.errSlugLen,
            errConflict: c.errConflict,
            errServer: c.errServer,
            successTitle: c.successTitle,
            successBody: c.successBody,
            noScopeBody: c.noScopeBody,
            publishHint: c.publishHint,
            copy: t.codeBlock.copy,
            copied: t.codeBlock.copied,
            failed: t.codeBlock.failed,
            region: t.codeBlock.region,
            backHref: "dashboard",
            backLabel: t.dash.nav.home,
          }}
        />
      </div>
    </DashboardShell>
  );
}
