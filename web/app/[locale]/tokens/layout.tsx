import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";

/// /tokens 세그먼트 인증 가드(#222) — dashboard/layout.tsx와 동일 패턴. 세션 쿠키가 없거나
/// 무효면 로그인으로 리다이렉트한다.
export default async function TokensLayout({
  params,
  children,
}: {
  params: Promise<{ locale: string }>;
  children: React.ReactNode;
}) {
  const { locale } = await params;
  const me = await getSessionUser();
  if (!me) {
    redirect(`/${locale}/login`);
  }
  return children;
}
