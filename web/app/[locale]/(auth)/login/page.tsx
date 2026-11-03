import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { AuthForm } from "@/components/AuthForm";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return { title: `${t.auth.loginTitle} — Swift Registry` };
}

export default async function LoginPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  return (
    <AuthForm
      locale={locale}
      mode="login"
      labels={{
        title: t.auth.loginTitle,
        totpCode: t.auth.totpCode,
        recoveryCode: t.auth.recoveryCode,
        passkey: t.auth.passkey,
        ssoLogin: t.auth.ssoLogin,
        ssoSlug: t.auth.ssoSlug,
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
