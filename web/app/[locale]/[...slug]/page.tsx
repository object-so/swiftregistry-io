import Link from "next/link";

/// 아직 빌드되지 않은 내부 라우트(헤더 nav: packages/faq/pricing/status 등)에 대한 브랜드 플레이스홀더.
/// 실제 페이지가 추가되면(#67·#68) 그 라우트 파일이 이 catch-all보다 우선하므로 자연히 대체된다.
/// [locale] 레이아웃의 공통 크롬(헤더/푸터) 안에서 렌더되어 raw 404 대신 일관된 "준비 중" 화면을 보인다.
export default function ComingSoon() {
  return (
    <main className="mx-auto flex max-w-6xl flex-col items-start gap-5 px-6 py-24 sm:py-32">
      <span className="text-2xs font-semibold uppercase tracking-wider text-accent">
        준비 중
      </span>
      <h1 className="text-4xl font-extrabold tracking-tight text-ink">
        곧 제공됩니다
      </h1>
      <p className="max-w-xl text-md leading-relaxed text-ink-2">
        이 페이지는 현재 준비 중입니다. 다음 업데이트에서 제공될 예정입니다.
      </p>
      <Link
        href="/"
        className="rounded-lg bg-accent px-5 py-3 text-sm font-semibold text-on-accent transition-colors hover:bg-accent-hover"
      >
        홈으로 돌아가기
      </Link>
    </main>
  );
}
