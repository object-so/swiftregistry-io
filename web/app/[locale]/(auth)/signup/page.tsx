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
  return { title: `${t.auth.signupTitle} — Swift Registry` };
}

export default async function SignupPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  return (
    <AuthForm
      locale={locale}
      mode="signup"
      labels={{
        title: t.auth.signupTitle,
        email: t.auth.email,
        password: t.auth.password,
        name: t.auth.name,
        submit: t.auth.signup,
        alt: t.auth.toLogin,
        altHref: "login",
        error: t.auth.signupError,
        serverError: t.auth.serverError,
        blurb: t.auth.signupBlurb,
        noCard: t.auth.signupNoCard,
        terms: t.auth.signupTerms,
        sentMessage: t.auth.signupSent,
        codeCopy: t.codeBlock.copy,
        codeCopied: t.codeBlock.copied,
        codeFailed: t.codeBlock.failed,
        codeRegion: t.codeBlock.region,
      }}
    />
  );
}
