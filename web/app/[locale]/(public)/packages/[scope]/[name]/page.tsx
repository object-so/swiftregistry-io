import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { findMockPackage } from "@/lib/api/mock";
import { CodeBlock } from "@/components/CodeBlock";
import { MockDataNotice } from "@/components/MockDataNotice";

export async function generateMetadata({
  params,
}: {
  params: Promise<{ locale: string; scope: string; name: string }>;
}): Promise<Metadata> {
  const { scope, name } = await params;
  const pkg = findMockPackage(scope, name);
  return {
    title: pkg
      ? `${pkg.scope}.${pkg.name} — Swift Registry`
      : "Swift Registry",
    description: pkg?.summary,
  };
}

export default async function PackageDetailPage({
  params,
}: {
  params: Promise<{ locale: string; scope: string; name: string }>;
}) {
  const { locale, scope, name } = await params;
  const t = getDictionary(locale);
  const pkg = findMockPackage(scope, name);
  if (!pkg) {
    notFound();
  }

  const id = `${pkg.scope}.${pkg.name}`;
  // 셸 명령과 Swift 매니페스트를 각각 복사 가능한 블록으로 분리한다 — 혼합 복사는 터미널·Package.swift
  // 어느 쪽에도 붙여넣기 무효이기 때문(#68 Codex).
  const registerCode = `swift package-registry set https://registry.swiftregistry.io`;
  const dependencyCode = `.package(id: "${id}", from: "${pkg.latestVersion}")`;

  return (
    <main className="mx-auto max-w-3xl px-6 py-16 sm:py-20">
      <Link
        href={`/${locale}/packages`}
        className="text-sm text-ink-3 transition-colors hover:text-ink"
      >
        ← {t.package.back}
      </Link>

      <div className="mt-4">
        <MockDataNotice text={t.packages.mockNotice} />
      </div>

      <h1 className="mt-4 text-3xl font-extrabold tracking-tight text-ink">
        <span className="text-ink-3">{pkg.scope}.</span>
        {pkg.name}
      </h1>
      <p className="mt-3 text-md leading-relaxed text-ink-2">{pkg.summary}</p>
      <p className="mt-2 text-sm tabular-nums text-ink-3">
        {t.packages.latest} {pkg.latestVersion} ·{" "}
        {pkg.downloads30d.toLocaleString(locale)} · {t.packages.downloads}
      </p>

      <section className="mt-10">
        <h2 className="text-md font-bold tracking-snug text-ink">
          {t.package.install}
        </h2>
        <p className="mt-2 text-sm leading-relaxed text-ink-2">
          {t.package.installDesc}
        </p>

        <p className="mt-4 text-xs font-semibold text-ink-2">
          1. {t.package.register}
        </p>
        <div className="mt-2">
          <CodeBlock
            code={registerCode}
            language="bash"
            copyLabel={t.codeBlock.copy}
            copiedLabel={t.codeBlock.copied}
            failedLabel={t.codeBlock.failed}
            regionLabel={t.codeBlock.region}
          />
        </div>

        <p className="mt-4 text-xs font-semibold text-ink-2">
          2. {t.package.addDependency}
        </p>
        <div className="mt-2">
          <CodeBlock
            code={dependencyCode}
            language="swift"
            copyLabel={t.codeBlock.copy}
            copiedLabel={t.codeBlock.copied}
            failedLabel={t.codeBlock.failed}
            regionLabel={t.codeBlock.region}
          />
        </div>
      </section>

      <section id="releases" className="mt-10">
        <h2 className="text-md font-bold tracking-snug text-ink">
          {t.package.releases}
        </h2>
        {/* 구현된 보안 보증만 표기(불변·SHA-256). 서명·권고 등 미구현/데이터 없음은 표시하지 않는다. */}
        <p className="mt-1.5 flex items-center gap-1.5 text-2xs text-ink-3">
          <svg
            width="12"
            height="12"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            strokeWidth="2.4"
            aria-hidden="true"
            className="shrink-0 text-success"
          >
            <path d="M20 6 9 17l-5-5" />
          </svg>
          {t.package.verified}
        </p>
        <ul className="mt-3 divide-y divide-line overflow-hidden rounded-xl border border-line bg-surface">
          {pkg.releases.map((r) => (
            <li
              key={r.version}
              className="flex items-center justify-between px-5 py-3.5"
            >
              <span className="text-sm font-semibold tabular-nums text-ink">
                {r.version}
              </span>
              <span className="text-2xs tabular-nums text-ink-3">
                {t.package.published}{" "}
                {/* UTC로 고정 포맷 — 빌드 머신 타임존에 따라 날짜가 하루 어긋나지 않게. */}
                {new Date(r.publishedAt).toLocaleDateString(locale, {
                  timeZone: "UTC",
                })}
              </span>
            </li>
          ))}
        </ul>
      </section>
    </main>
  );
}
