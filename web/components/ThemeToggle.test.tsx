import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { ThemeToggle } from "./ThemeToggle";
afterEach(() => { cleanup(); localStorage.clear(); document.documentElement.removeAttribute("data-theme"); vi.restoreAllMocks(); vi.unstubAllGlobals(); });
it.each(["light", "dark"])("restores stored %s when an error document retained the opposite server attribute", theme => {
  localStorage.setItem("theme", theme);document.documentElement.setAttribute("data-theme", theme === "light" ? "dark" : "light");
  render(<ThemeToggle label="Theme" />);const button = screen.getByRole("button", { name: "Theme" });
  expect(document.documentElement).toHaveAttribute("data-theme", theme);expect(button).toHaveAttribute("aria-pressed", String(theme === "light"));
  fireEvent.click(button);const next = theme === "light" ? "dark" : "light";
  expect(document.documentElement).toHaveAttribute("data-theme", next);expect(localStorage.getItem("theme")).toBe(next);
});
it("restores the system preference without a stored selection", () => {
  localStorage.clear();document.documentElement.setAttribute("data-theme", "dark");vi.stubGlobal("matchMedia", () => ({ matches: true }));
  render(<ThemeToggle label="Theme" />);expect(document.documentElement).toHaveAttribute("data-theme", "light");
});
it("retains the document selection if storage is unavailable", () => {
  document.documentElement.setAttribute("data-theme", "light");vi.spyOn(Storage.prototype, "getItem").mockImplementation(() => { throw new Error("unavailable"); });
  render(<ThemeToggle label="Theme" />);expect(screen.getByRole("button")).toHaveAttribute("aria-pressed", "true");
});
it("keeps desktop and mobile controls synchronized with the same document theme", async () => {
  localStorage.setItem("theme", "dark");
  render(<><ThemeToggle label="Desktop theme" /><ThemeToggle label="Mobile theme" /></>);
  const desktop = screen.getByRole("button", { name: "Desktop theme" });
  const mobile = screen.getByRole("button", { name: "Mobile theme" });
  fireEvent.click(mobile);
  await waitFor(() => expect(desktop).toHaveAttribute("aria-pressed", "true"));
  expect(mobile).toHaveAttribute("aria-pressed", "true");
  fireEvent.click(desktop);
  await waitFor(() => expect(mobile).toHaveAttribute("aria-pressed", "false"));
  expect(document.documentElement).toHaveAttribute("data-theme", "dark");
});
