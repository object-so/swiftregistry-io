import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { AppShell } from "@/components/AppShell";

/// 인증된 앱 세그먼트(/dashboard, /tokens, /billing) 공통 가드+셸(#230).
/// 세그먼트별로 흩어져 있던 가드(dashboard/layout.tsx, tokens/layout.tsx)를 여기로 통합한다 —
/// billing은 이전엔 미가드였으나(#283 실데이터 연동 전이라 의도적으로 뺐던 것), 이제 모든 앱
/// 화면에 같은 인증 경계를 일관 적용하는 쪽이 맞다(비인증 상태에서 mock billing 노출도 줄어든다).
export default async function AppLayout({
  params,
  children,
}: {
  params: Promise<{ locale: string }>;
  children: React.ReactNode;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);
  const me = await getSessionUser();
  if (!me) {
    redirect(`/${locale}/login`);
  }
  return (
    <AppShell locale={locale} dict={t} me={me}>
      {children}
    </AppShell>
  );
}
