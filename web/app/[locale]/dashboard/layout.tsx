import { redirect } from "next/navigation";
import { getSessionUser } from "@/lib/auth/session";

/// /dashboard 세그먼트 인증 가드(#222) — 세션 쿠키가 없거나 무효면 로그인으로 리다이렉트한다.
/// 다른 앱 세그먼트(/tokens, /billing)의 가드는 별도 스코프(#277 해결 후 tokens 데이터 연동과 함께).
export default async function DashboardLayout({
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
