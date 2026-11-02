import { describe, expect, it } from "vitest";
import { legalPublished, parseLegal } from "./legal";

describe("legalPublished", () => {
  it("stays private unless explicitly published", () => {
    expect(legalPublished({})).toBe(false);
    expect(legalPublished({ LEGAL_PUBLISHED: "1" })).toBe(false);
    expect(legalPublished({ LEGAL_PUBLISHED: "true" })).toBe(true);
  });
});

describe("parseLegal", () => {
  it("parses the subset used by legal drafts", () => {
    const blocks = parseLegal("# T\n\n> n\n\n## H\n\n문단\n\n- a\n- b\n\n1. x\n2. y\n\n| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |\n");
    expect(blocks).toEqual([
      { kind: "h1", text: "T" },
      { kind: "note", text: "n" },
      { kind: "h2", text: "H" },
      { kind: "p", text: "문단" },
      { kind: "ul", items: ["a", "b"] },
      { kind: "ol", items: ["x", "y"] },
      { kind: "table", head: ["A", "B"], rows: [["1", "2"], ["3", "4"]] },
    ]);
  });

  it("keeps markup as text", () => {
    expect(parseLegal("<script>x</script>")).toEqual([{ kind: "p", text: "<script>x</script>" }]);
  });
});
