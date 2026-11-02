import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";
import { AuthForm } from "@/components/AuthForm";
import { signupEnabled } from "@/lib/signup";

// 가입 허용 여부를 요청 시점 환경변수로 판정한다(빌드 시점 고정 방지).
export const dynamic = "force-dynamic";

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
  if (!signupEnabled(process.env)) {
    return (
      <main className="mx-auto max-w-md px-6 py-24">
        <h1 className="text-2xl font-semibold">{t.auth.signupTitle}</h1>
        <p role="status" className="mt-4 text-sm opacity-80">
          {t.auth.signupClosed}
        </p>
      </main>
    );
  }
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
