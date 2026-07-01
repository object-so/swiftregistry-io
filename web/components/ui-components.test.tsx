import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { Badge } from "./Badge";
import { Button } from "./Button";
import { Card } from "./Card";
import { MetricCard } from "./MetricCard";

describe("Button", () => {
  it("클릭 핸들러가 호출되고 기본 type=button이다", () => {
    const onClick = vi.fn();
    render(<Button onClick={onClick}>시작하기</Button>);
    const button = screen.getByRole("button", { name: "시작하기" });
    expect(button).toHaveAttribute("type", "button");
    fireEvent.click(button);
    expect(onClick).toHaveBeenCalledTimes(1);
  });

  it("disabled면 클릭되지 않는다", () => {
    const onClick = vi.fn();
    render(
      <Button disabled onClick={onClick}>
        비활성
      </Button>,
    );
    fireEvent.click(screen.getByRole("button", { name: "비활성" }));
    expect(onClick).not.toHaveBeenCalled();
  });

  it("variant별 토큰 클래스를 적용한다", () => {
    render(<Button variant="secondary">보조</Button>);
    expect(screen.getByRole("button", { name: "보조" }).className).toContain(
      "border-line",
    );
  });
});

describe("Card", () => {
  it("1px 보더·surface 토큰으로 children을 렌더한다", () => {
    render(<Card data-testid="card">내용</Card>);
    const card = screen.getByTestId("card");
    expect(card).toHaveTextContent("내용");
    expect(card.className).toContain("border-line");
    expect(card.className).toContain("bg-surface");
  });
});

describe("Badge", () => {
  it("상태 텍스트를 렌더하고 점은 스크린리더에서 숨긴다(색만으로 전달 금지)", () => {
    render(<Badge status="success">정상</Badge>);
    const badge = screen.getByText("정상");
    expect(badge.className).toContain("text-success");
    const dot = badge.querySelector('[aria-hidden="true"]');
    expect(dot).not.toBeNull();
  });

  it.each([
    ["info", "text-info"],
    ["warning", "text-warning"],
    ["error", "text-error"],
    ["neutral", "text-ink-2"],
  ] as const)("status=%s → %s 토큰", (status, cls) => {
    render(<Badge status={status}>{status}</Badge>);
    expect(screen.getByText(status).className).toContain(cls);
  });
});

describe("MetricCard", () => {
  it("라벨·값·단위·증감을 렌더한다", () => {
    render(
      <MetricCard
        label="다운로드 (30일)"
        value="1.2M"
        unit="req"
        delta={{ value: "+8.4%", direction: "up" }}
      />,
    );
    expect(screen.getByText("다운로드 (30일)")).toBeInTheDocument();
    expect(screen.getByText("1.2M")).toBeInTheDocument();
    expect(screen.getByText("req")).toBeInTheDocument();
    const delta = screen.getByText("+8.4%");
    expect(delta.className).toContain("text-success");
  });

  it("감소는 error 토큰으로 표시한다", () => {
    render(
      <MetricCard
        label="오류율"
        value="0.4%"
        delta={{ value: "-0.1%p", direction: "down" }}
      />,
    );
    expect(screen.getByText("-0.1%p").className).toContain("text-error");
  });
});
