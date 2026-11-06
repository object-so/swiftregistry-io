import { render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { Logo } from "./Logo";

describe("Logo", () => {
  it("keeps the symbol decorative next to its visible wordmark", () => {
    const { container } = render(<Logo />);
    expect(screen.getByText("Swift Registry")).toBeVisible();
    expect(container.querySelector("img")).toHaveAttribute("alt", "");
    expect(container.querySelector("img")).toHaveAttribute("src", "/brand/swift-registry-symbol.png");
    expect(screen.queryByRole("img")).not.toBeInTheDocument();
  });

  it("names the brand when the wordmark is hidden", () => {
    render(<Logo iconOnly />);
    expect(screen.getByRole("img", { name: "Swift Registry" })).toBeVisible();
    expect(screen.queryByText("Swift Registry")).not.toBeInTheDocument();
  });
});
