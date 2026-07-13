import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { publicPackages } from "@/lib/api/mock";
import PackageDetailPage from "./page";

// 실제 mock 패키지로 렌더(존재해야 notFound가 아님).
const pkg = publicPackages[0];

async function renderPage(locale: string) {
  render(
    await PackageDetailPage({
      params: Promise.resolve({
        locale,
        scope: pkg.scope,
        name: pkg.name,
      }),
    }),
  );
}

describe("PackageDetailPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale);
    await renderPage(locale);

    // 패키지 id가 유일한 h1에 렌더된다.
    expect(
      screen.getByRole("heading", { level: 1, name: new RegExp(pkg.name) }),
    ).toBeInTheDocument();
    // 정직한 보안 보증(불변·SHA-256, 디자인 리프레시로 추가).
    expect(screen.getByText(t.package.verified)).toBeInTheDocument();
    // 설치 섹션이 렌더된다.
    expect(
      screen.getByRole("heading", { level: 2, name: t.package.install }),
    ).toBeInTheDocument();
    // 정직성: 다운로드 수 등 예시 데이터임을 고지한다(#264).
    expect(screen.getByText(t.packages.mockNotice)).toBeInTheDocument();
  });
});
