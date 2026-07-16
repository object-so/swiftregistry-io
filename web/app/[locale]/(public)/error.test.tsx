import { render, screen, fireEvent } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import ErrorBoundary from "./error";

// error 바운더리는 usePathname으로 요청 로케일을 판별한다 — en 경로를 모킹.
vi.mock("next/navigation", () => ({
  usePathname: () => "/en/dashboard",
}));

describe("ErrorBoundary", () => {
  afterEach(() => vi.restoreAllMocks());

  it("요청 로케일(en)로 에러 상태를 렌더하고 재시도/홈을 제공한다", () => {
    // useEffect의 console.error 로깅은 테스트 출력에서 억제한다.
    vi.spyOn(console, "error").mockImplementation(() => {});
    const t = getDictionary("en").appError;
    const reset = vi.fn();
    const err = Object.assign(new Error("secret internal detail"), {
      digest: "abc123",
    });

    render(<ErrorBoundary error={err} reset={reset} />);

    expect(
      screen.getByRole("heading", { level: 1, name: t.title }),
    ).toBeInTheDocument();
    expect(screen.getByText(t.body)).toBeInTheDocument();
    // 보안: 에러 내부 메시지/digest는 화면에 노출하지 않는다.
    expect(
      screen.queryByText(/secret internal detail/),
    ).not.toBeInTheDocument();
    expect(screen.queryByText(/abc123/)).not.toBeInTheDocument();
    // 홈 링크는 요청 로케일(en) — 주변 셸과 일치.
    expect(screen.getByRole("link", { name: t.home })).toHaveAttribute(
      "href",
      "/en",
    );
    // 재시도 버튼이 reset을 호출한다.
    fireEvent.click(screen.getByRole("button", { name: t.retry }));
    expect(reset).toHaveBeenCalledTimes(1);
  });
});
