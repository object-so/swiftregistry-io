import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { AuthForm } from "@/components/AuthForm";
import { headers } from "next/headers";
import { configuredHostMigration, isLegacyHost } from "@/lib/host-migration";
import { socialLoginState } from "@/lib/auth/social-login";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.auth.loginTitle} — Swift Registry`, referrer: "no-referrer" };
}

export default async function LoginPage({
  params,
  searchParams,
}: {
  params: Promise<{ locale: string }>;
  searchParams?: Promise<{ social?: string | string[] }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const migration = configuredHostMigration();
  const legacyRecovery = migration && isLegacyHost(migration, (await headers()).get("host"))
    ? { until: new Date(migration.until).toISOString().replace(".000Z", "Z"), loginURL: new URL(`/${locale}/login`, migration.primary).toString() }
    : undefined;
  const state = legacyRecovery ? null : socialLoginState((await searchParams)?.social);
  return (
    <AuthForm
      key={`${locale}:${state ?? "password"}:${Boolean(legacyRecovery)}`}
      locale={locale}
      mode="login"
      legacyRecovery={legacyRecovery}
      socialState={state}
      labels={{
        title: t.auth.loginTitle,
        migration: t.auth.migration,
        totpCode: t.auth.totpCode,
        recoveryCode: t.auth.recoveryCode,
        passkey: t.auth.passkey,
        passkeyError: t.auth.passkeyError,
        otherMethods: t.auth.social.otherMethods,
        pending: t.auth.social.pending,
        or: t.auth.social.or,
        ssoLogin: t.auth.ssoLogin,
        ssoSlug: t.auth.ssoSlug,
        social: legacyRecovery ? undefined : t.auth.social,
        email: t.auth.email,
        password: t.auth.password,
        submit: t.auth.login,
        alt: t.auth.toSignup,
        altHref: "signup",
        error: t.auth.error,
        serverError: t.auth.serverError,
        forgotPassword: t.recovery.forgotTitle,
      }}
    />
  );
}
