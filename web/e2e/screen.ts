import { readFileSync } from "node:fs";
import { expect, type Locator, type Page } from "@playwright/test";
import type { Dictionary } from "../lib/i18n";

/** Every language, theme and viewport of a risk screen, checked separately. */
export const screenCases = (["ko", "en", "ja"] as const).flatMap(locale => (["dark", "light"] as const).flatMap(theme =>
  ([[390, 844], [1280, 900]] as const).map(([width, height]) => ({ locale, theme, width, height }))));

export function messages(locale: string): Dictionary {
  return JSON.parse(readFileSync(new URL(`../messages/${locale}.json`, import.meta.url), "utf8"));
}

export async function useScreen(page: Page, { theme, width, height }: Omit<(typeof screenCases)[number], "locale">) {
  await page.setViewportSize({ width, height });
  await page.emulateMedia({ reducedMotion: "reduce" });
  await page.addInitScript(value => localStorage.setItem("theme", value), theme);
}

export async function expectVariant(page: Page, locale: string, theme: string) {
  await expect(page.locator("html")).toHaveAttribute("data-theme", theme);
  await expect(page.locator("html")).toHaveAttribute("lang", locale);
}

export async function expectNoHorizontalOverflow(page: Page) {
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(page.viewportSize()!.width);
}

/** `idle` lists live regions the screen keeps mounted without text, as "idle status". */
export async function expectScreen(page: Page, heading: Locator, idle: string[] = []) {
  await expect(heading).toBeVisible();
  await expectNoHorizontalOverflow(page);
  expect.soft(await page.evaluate(() => {
    const problems: string[] = [];
    const describe = (node: Element) => `${node.tagName} "${node.getAttribute("aria-label") ?? node.textContent}"`;
    for (const node of document.querySelectorAll("header a, header button, main a, main button, main input")) {
      if (!node.checkVisibility()) continue;
      const box = node.getBoundingClientRect();
      // Select truncates its value in an inner span; inputs scroll their own text.
      const text = node.getAttribute("role") === "combobox" ? node.querySelector(".truncate")! : node;
      const cut = node.tagName !== "INPUT" && text.clientWidth > 0 && text.scrollWidth > text.clientWidth + 1;
      let hidden = box.left < 0 || box.right > innerWidth;
      for (let parent = node.parentElement; parent; parent = parent.parentElement) {
        const edge = parent.getBoundingClientRect();
        if (/hidden|clip/.test(getComputedStyle(parent).overflow) && (box.left < edge.left || box.right > edge.right + 1
          || box.top < edge.top || box.bottom > edge.bottom + 1)) hidden = true;
      }
      if (cut || hidden) problems.push(`clipped ${describe(node)}`);
    }
    for (const row of document.querySelectorAll<HTMLTableRowElement>("main tr")) {
      const texts = [...row.cells].map(cell => {
        const range = document.createRange();
        range.selectNodeContents(cell);
        return range.getBoundingClientRect();
      });
      texts.forEach((text, index) => {
        if (index && text.width && text.left - texts[index - 1].right < 8) problems.push(`cramped column ${describe(row.cells[index])}`);
      });
    }
    for (const node of document.querySelectorAll("main button + button")) {
      const box = node.getBoundingClientRect(), previous = node.previousElementSibling!.getBoundingClientRect();
      if (box.width && box.top < previous.bottom && box.bottom > previous.top && box.left - previous.right < 8) problems.push(`touching ${describe(node)}`);
    }
    // React renders a missing message key as an empty element.
    for (const node of document.querySelectorAll("main :is(h1, h2, legend, label, p, dt, dd, th, a, button)")) {
      if (node.checkVisibility() && !node.textContent?.trim()) problems.push(node.getAttribute("role") === "status" ? "idle status" : `empty ${node.outerHTML.slice(0, 120)}`);
    }
    if (/undefined|\[object Object\]|operatorAuth\./.test(document.body.innerText)) problems.push("unresolved message");
    return problems;
  })).toEqual(idle);
}
