import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import DocsNav from "./DocsNav";

// 현재 경로를 migration 문서로 모킹.
vi.mock("next/navigation", () => ({
  usePathname: () => "/en/docs/migration",
}));

describe("DocsNav", () => {
  it("전달된 항목과 활성 상태를 렌더한다", () => {
    const t = getDictionary("en");
    const items = [
      { href: "/en/docs/basics", label: t.basics.title },
      { href: "/en/docs/migration", label: t.migration.title },
      { href: "/en/docs/xcode", label: t.xcode.title },
    ];
    render(<DocsNav items={items} label={t.docsLabel} />);

    expect(
      screen.getByRole("link", { name: t.basics.title }),
    ).toHaveAttribute("href", "/en/docs/basics");
    expect(
      screen.getByRole("link", { name: t.xcode.title }),
    ).toHaveAttribute("href", "/en/docs/xcode");
    // 현재 페이지(migration)는 aria-current="page".
    expect(
      screen.getByRole("link", { name: t.migration.title }),
    ).toHaveAttribute("aria-current", "page");
  });
});
