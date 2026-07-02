import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";
import { getDictionary } from "@/lib/i18n";
import { findMockPackage } from "@/lib/api/mock";
import { CodeBlock } from "@/components/CodeBlock";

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
  const installCode = [
    `swift package-registry set https://registry.swiftregistry.io`,
    ``,
    `// Package.swift`,
    `.package(id: "${id}", from: "${pkg.latestVersion}")`,
  ].join("\n");

  return (
    <main className="mx-auto max-w-3xl px-6 py-16 sm:py-20">
      <Link
        href={`/${locale}/packages`}
        className="text-sm text-ink-3 transition-colors hover:text-ink"
      >
        ← {t.package.back}
      </Link>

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
        <div className="mt-3">
          <CodeBlock
            code={installCode}
            language="swift"
            copyLabel={t.codeBlock.copy}
            copiedLabel={t.codeBlock.copied}
            failedLabel={t.codeBlock.failed}
            regionLabel={t.codeBlock.region}
          />
        </div>
      </section>

      <section className="mt-10">
        <h2 className="text-md font-bold tracking-snug text-ink">
          {t.package.releases}
        </h2>
        <ul className="mt-3 divide-y divide-line overflow-hidden rounded-lg border border-line bg-surface">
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
