import { renderToStaticMarkup } from "react-dom/server";
import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { SSOLogin } from "./SSOLogin";

it("SSO 입력을 명시적으로 열고 접어도 조직 식별자를 유지한다", () => {
  render(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" />);
  const toggle = screen.getByRole("button", { name: "SSO로 로그인" });
  expect(toggle).toBeEnabled();
  expect(toggle).toHaveAttribute("aria-expanded", "false");
  expect(screen.queryByRole("textbox")).not.toBeInTheDocument();
  fireEvent.click(toggle);
  expect(toggle).toHaveAttribute("aria-expanded", "true");
  const input = screen.getByRole("textbox", { name: "조직 식별자" });
  expect(input).toBeRequired();
  expect(input).toHaveAttribute("maxlength", "63");
  fireEvent.change(input, { target: { value: "my-team" } });
  fireEvent.click(toggle); fireEvent.click(toggle);
  expect(screen.getByRole("textbox", { name: "조직 식별자" })).toHaveValue("my-team");
  expect(toggle).toHaveAttribute("type", "button");
});

it("이벤트 처리 준비 전 서버 마크업의 SSO 버튼을 비활성화한다", () => {
  const html = renderToStaticMarkup(<SSOLogin label="SSO로 로그인" slugLabel="조직 식별자" />);
  expect(html).toMatch(/<button[^>]*disabled=""/);
});
