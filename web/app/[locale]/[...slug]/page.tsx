import Link from "next/link";
import { notFound } from "next/navigation";
import { getDictionary } from "@/lib/i18n";

/// 헤더 nav/CTA가 노출하지만 아직 페이지가 없는 **알려진** 향후 라우트만 "준비 중"(200)으로 보인다.
/// 실제 페이지가 생기면 그 라우트 파일이 우선하므로, 페이지가 생긴 시점에 여기서 **제거**한다
/// (faq/pricing은 #67에서 제거 — 남겨두면 페이지 이동/삭제 회귀가 404 대신 조용한 200으로 가려진다).
/// login/signup은 prod에선 app 호스트로 가지만, 단일 호스트 로컬(APP_BASE 미설정)에선 상대경로로 폴백되어
/// 여기로 오므로 포함한다(404 대신 준비 중). packages/status는 #68에서 제거 예정.
const KNOWN_ROUTES = new Set(["packages", "status", "login", "signup"]);

/// 미빌드 nav 라우트용 브랜드 플레이스홀더. 그 외(오타·깊은 경로 등 미지 URL)는 진짜 404로 보내
/// 끊긴 링크를 가리거나 크롤러에 200을 주지 않는다. 문안은 현재 로케일로 번역된다.
export default async function ComingSoon({
  params,
}: {
  params: Promise<{ locale: string; slug: string[] }>;
}) {
  const { locale, slug } = await params;
  if (slug.length !== 1 || !KNOWN_ROUTES.has(slug[0])) {
    notFound();
  }
  const t = getDictionary(locale);

  return (
    <main className="mx-auto flex max-w-6xl flex-col items-start gap-5 px-6 py-24 sm:py-32">
      <span className="text-2xs font-semibold uppercase tracking-wider text-accent-ink">
        {t.comingSoon.eyebrow}
      </span>
      <h1 className="text-4xl font-extrabold tracking-tight text-ink">
        {t.comingSoon.title}
      </h1>
      <p className="max-w-xl text-md leading-relaxed text-ink-2">
        {t.comingSoon.body}
      </p>
      <Link
        href={`/${locale}`}
        className="rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
      >
        {t.comingSoon.home}
      </Link>
    </main>
  );
}
