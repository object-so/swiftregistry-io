import { cleanup, render, screen, within } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import DocsNav from "./DocsNav";

const path = vi.hoisted(() => ({ value: "/en/docs/migration" }));
vi.mock("next/navigation", () => ({ usePathname: () => path.value }));
afterEach(cleanup);
beforeEach(() => { path.value = "/en/docs/migration"; });
const t = getDictionary("en");
const props = {
  items: [
    { href: "/en/docs/basics", label: t.basics.title },
    { href: "/en/docs/migration", label: t.migration.title },
    { href: "/en/docs/xcode", label: t.xcode.title },
  ],
  label: t.docsLabel, rootHref: "/en/docs", contentsLabel: t.docsHome.contents, indexLabel: t.docsHome.allDocs,
};

describe("DocsNav", () => {
  it("renders the supplied topics and exactly one current page per navigation", () => {
    render(<DocsNav {...props} />);
    const nav = screen.getAllByRole("navigation")[0];
    expect(within(nav).getAllByRole("link")).toHaveLength(3);
    expect(within(nav).getByRole("link", { name: t.basics.title })).toHaveAttribute("href", "/en/docs/basics");
    expect(within(nav).getByRole("link", { name: t.xcode.title })).toHaveAttribute("href", "/en/docs/xcode");
    expect(nav.querySelectorAll('[aria-current="page"]')).toHaveLength(1);
    expect(within(nav).getByRole("link", { name: t.migration.title })).toHaveAttribute("aria-current", "page");
  });
  it("leaves the documentation hub free of the topic sidebar", () => {
    path.value = "/en/docs";
    const { container } = render(<DocsNav {...props} />);
    expect(container).toBeEmptyDOMElement();
  });
  it("keeps a native disclosure open on a same-path render and closes it on a new topic", () => {
    const { container, rerender } = render(<DocsNav {...props} />);
    const disclosure = container.querySelector("details")!;
    disclosure.open = true;
    rerender(<DocsNav {...props} />); expect(disclosure.open).toBe(true);
    path.value = "/en/docs/xcode";
    rerender(<DocsNav {...props} />); expect(disclosure.open).toBe(false);
    expect(container.querySelector("select")).toBeNull();
  });
});
