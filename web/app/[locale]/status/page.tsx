import type { Metadata } from "next";
import { getDictionary } from "@/lib/i18n";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string }>;
}): Promise<Metadata> {
  const { locale } = await params;
  const t = getDictionary(locale);
  return {
    title: `${t.status.title} — Swift Registry`,
    description: t.status.monitoringPending,
  };
}

export default async function StatusPage({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  const t = getDictionary(locale);

  return (
    <main className="mx-auto max-w-4xl px-6 py-16 sm:py-20">
      <div className="flex flex-wrap items-center justify-between gap-4">
        <h1 className="text-3xl font-extrabold tracking-tight text-ink">
          {t.status.title}
        </h1>
        {/* 전용 구독 플로우 전까지 업데이트가 실제 게시되는 저장소 릴리스로 보낸다(무동작 href="#" 대신). */}
        <a
          href="https://github.com/jaemyeong/swiftregistry-io/releases"
          className="rounded-lg border border-line px-4 py-2 text-sm font-semibold text-ink-2 transition-colors hover:border-line-strong hover:text-ink"
        >
          {t.status.subscribe}
        </a>
      </div>

      {/* 실시간 모니터링(전체 상태·컴포넌트별 상태·가동률)은 백엔드(#222) 전까지 연동되지
          않았다. 가짜 "정상 작동" 배너·컴포넌트 배지를 보여주면 아래 과거 인시던트
          섹션의 정직성 정책과 자기모순이 되므로(Codex 지적, PR #265), 전체를 하나의
          정직한 대기 상태로 통합한다. */}
      <div className="mt-8 flex items-center gap-3 rounded-xl border border-line bg-surface px-5 py-4">
        <span
          aria-hidden="true"
          className="h-3 w-3 shrink-0 rounded-full bg-ink-3"
        />
        <span className="text-md font-semibold text-ink">
          {t.status.monitoringPending}
        </span>
      </div>

      {/* 과거 인시던트 — 모니터링 백엔드(#222) 전까지 실제 인시던트 리포트가 없어 빈 상태를 강제한다. */}
      <h2 className="mt-10 text-sm font-semibold text-ink-2">
        {t.status.pastIncidents}
      </h2>
      <div className="mt-3 flex items-center gap-3 rounded-lg border border-line bg-surface px-5 py-4">
        <span
          aria-hidden="true"
          className="h-2.5 w-2.5 shrink-0 rounded-full bg-success"
        />
        <span className="text-sm text-ink-2">{t.status.noIncidents}</span>
      </div>
    </main>
  );
}
