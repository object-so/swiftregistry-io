import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import NotFound from "./not-found";

// not-found는 usePathname으로 요청 로케일을 판별한다 — en 경로를 모킹.
vi.mock("next/navigation", () => ({
  usePathname: () => "/en/does-not-exist",
}));

describe("NotFound", () => {
  it("요청 경로의 로케일(en)로 404를 렌더한다", () => {
    const t = getDictionary("en").error;
    render(<NotFound />);

    expect(screen.getByText(t.code)).toBeInTheDocument();
    expect(
      screen.getByRole("heading", { level: 1, name: t.title }),
    ).toBeInTheDocument();
    // 링크는 요청 로케일(en)로 — 주변 셸과 일치.
    expect(screen.getByRole("link", { name: t.home })).toHaveAttribute(
      "href",
      "/en",
    );
    expect(screen.getByRole("link", { name: t.status })).toHaveAttribute(
      "href",
      "/en/status",
    );
  });
});
