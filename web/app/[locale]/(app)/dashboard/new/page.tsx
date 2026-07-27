import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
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
  // (app)/layout.tsx의 가드는 클라이언트 네비게이션에서 재실행되지 않는다 — 세션 만료 후
  // 사이드바로 이 페이지에 진입해도 안전하도록 페이지 자신도 재확인한다(Codex #287 지적,
  // billing/tokens/mirrors와 동일 패턴).
  if (!(await getSessionUser())) redirect(`/${locale}/login`);
  const c = t.dash.create;

  return (
    <>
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
            errReservedScope: c.errReservedScope,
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
    </>
  );
}
