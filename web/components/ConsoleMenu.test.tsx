import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { ConsoleMenu } from "./ConsoleMenu";

it("실제 사용자 콘솔만 열고 운영자 진입을 비활성으로 유지한다", () => {
  render(<ConsoleMenu href="https://app.example.test/ko/dashboard" labels={{ console: "콘솔", userConsole: "사용자 콘솔", operatorConsole: "운영자 콘솔", operatorUnavailable: "준비 중" }} />);
  const trigger = screen.getByRole("button", { name: "콘솔" });
  fireEvent.keyDown(trigger, { key: "ArrowDown" });
  const user = screen.getByRole("menuitem", { name: "사용자 콘솔" });
  expect(user).toHaveFocus();
  expect(user).toHaveAttribute("href", "https://app.example.test/ko/dashboard");
  expect(screen.getByRole("menuitem", { name: "운영자 콘솔 준비 중" })).toBeDisabled();
  fireEvent.keyDown(user, { key: "Escape" });
  expect(screen.queryByRole("menu")).not.toBeInTheDocument();
  expect(trigger).toHaveFocus();
  fireEvent.click(trigger); fireEvent.pointerDown(document.body);
  expect(trigger).toHaveAttribute("aria-expanded", "false");
});
