import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { getDictionary, defaultLocale } from "@/lib/i18n";
import NotFound from "./not-found";

describe("NotFound", () => {
  it("404 핵심 콘텐츠를 기본 로케일로 렌더한다", () => {
    const t = getDictionary(defaultLocale).error;
    render(<NotFound />);

    expect(screen.getByText(t.code)).toBeInTheDocument();
    expect(
      screen.getByRole("heading", { level: 1, name: t.title }),
    ).toBeInTheDocument();
    // 홈 링크는 기본 로케일 루트로.
    expect(screen.getByRole("link", { name: t.home })).toHaveAttribute(
      "href",
      `/${defaultLocale}`,
    );
    // 상태 링크(실존 라우트).
    expect(screen.getByRole("link", { name: t.status })).toHaveAttribute(
      "href",
      `/${defaultLocale}/status`,
    );
  });
});
