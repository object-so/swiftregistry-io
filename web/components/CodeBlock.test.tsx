import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CodeBlock } from "./CodeBlock";

const CODE = "swift package-registry set https://registry.swiftregistry.io";

function stubClipboard(writeText: (text: string) => Promise<void>) {
  Object.defineProperty(navigator, "clipboard", {
    value: { writeText },
    configurable: true,
  });
}

describe("CodeBlock", () => {
  beforeEach(() => {
    vi.useFakeTimers();
  });
  afterEach(() => {
    vi.useRealTimers();
  });

  it("코드 텍스트와 언어 라벨을 렌더한다", () => {
    render(<CodeBlock code={CODE} language="bash" />);
    expect(screen.getByText(CODE)).toBeInTheDocument();
    expect(screen.getByText("bash")).toBeInTheDocument();
  });

  it("가로 스크롤 코드 영역이 키보드로 포커스 가능하고 접근 가능한 이름을 가진다", () => {
    render(<CodeBlock code={CODE} language="bash" />);
    const region = screen.getByRole("region", { name: "코드 (bash)" });
    expect(region).toHaveAttribute("tabindex", "0");
  });

  it("복사 버튼이 코드를 클립보드에 쓰고 피드백 후 2초 뒤 원복한다", async () => {
    const writeText = vi.fn().mockResolvedValue(undefined);
    stubClipboard(writeText);
    render(<CodeBlock code={CODE} />);

    const button = screen.getByRole("button", { name: "복사" });
    fireEvent.click(button);
    // 클립보드 쓰기(비동기 마이크로태스크) 완료를 기다린다.
    await vi.waitFor(() => expect(button).toHaveTextContent("복사됨"));
    expect(writeText).toHaveBeenCalledWith(CODE);
    expect(button).toHaveAttribute("aria-live", "polite");

    vi.advanceTimersByTime(2000);
    await vi.waitFor(() => expect(button).toHaveTextContent("복사"));
  });

  it("클립보드 실패 시 실패 피드백을 보인다", async () => {
    stubClipboard(vi.fn().mockRejectedValue(new Error("denied")));
    render(<CodeBlock code={CODE} failedLabel="복사 실패" />);

    fireEvent.click(screen.getByRole("button", { name: "복사" }));
    await vi.waitFor(() =>
      expect(screen.getByRole("button")).toHaveTextContent("복사 실패"),
    );
  });

  it("라벨 props로 로케일 문자열을 덮어쓸 수 있다", () => {
    render(<CodeBlock code={CODE} copyLabel="Copy" />);
    expect(screen.getByRole("button", { name: "Copy" })).toBeInTheDocument();
  });

  it.each([true, false])("단일 명령 복사의 성공/실패를 알린다: %s", async (success) => {
    const writeText = success ? vi.fn().mockResolvedValue(undefined) : vi.fn().mockRejectedValue(new Error("denied"));
    stubClipboard(writeText);
    render(<CodeBlock compact code={CODE} />);
    const button = screen.getByRole("button", { name: `${CODE} 복사` });
    fireEvent.click(button);
    await vi.waitFor(() => expect(button).toHaveTextContent(success ? "복사됨" : "복사 실패"));
    expect(writeText).toHaveBeenCalledWith(CODE);
    expect(button).toHaveAttribute("aria-live", "polite");
  });
});
