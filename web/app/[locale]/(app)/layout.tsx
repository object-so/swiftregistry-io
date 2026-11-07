import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { getSessionUser } from "@/lib/auth/session";
import { AppShell } from "@/components/AppShell";

/// 인증된 앱 세그먼트(/dashboard, /tokens, /billing) 공통 가드+셸(#230).
/// 세그먼트별로 흩어져 있던 가드(dashboard/layout.tsx, tokens/layout.tsx)를 여기로 통합한다 —
/// billing은 이전엔 미가드였으나(#283 실데이터 연동 전이라 의도적으로 뺐던 것), 이제 모든 앱
/// 화면에 같은 인증 경계를 일관 적용하는 쪽이 맞다(비인증 상태에서 mock billing 노출도 줄어든다).
export const metadata: Metadata = { robots: { index: false, follow: false } };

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
  // AppShell은 클라이언트 컴포넌트라 여기 넘기는 값은 그대로 번들에 직렬화된다 — Dictionary
  // 전체(로케일당 ~34-40KB)가 아니라 실제로 쓰는 라벨만 추려 넘긴다(#236 PR #257 교훈 재적용,
  // Codex #287 지적).
  return (
    <AppShell
      locale={locale}
      me={me}
      labels={{
        wordmark: t.wordmark,
        nav: t.dash.nav,
        logout: t.dash.logout,
        logoutError: t.dash.logoutError,
        preview: t.dash.preview,
        theme: t.actions.theme,
        language: t.actions.language,
        consoleName: t.nav.userConsole,
        navigation: t.dash.navigation,
        closeMenu: t.dash.closeMenu,
        memberships: t.dash.memberships,
        noMemberships: t.dash.noMemberships,
        createOrg: t.dash.create.newTitle,
        sections: t.dash.sections,
      }}
    >
      {children}
    </AppShell>
  );
}
