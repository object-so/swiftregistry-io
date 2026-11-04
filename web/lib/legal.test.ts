import { beforeEach, describe, expect, it, vi } from "vitest";
import { legalPublished, parseLegal, loadLegal } from "./legal";

describe("legalPublished", () => {
  it("publishes by default and closes only for false", () => {
    expect(legalPublished({})).toBe(true);
    expect(legalPublished({ LEGAL_PUBLISHED: "1" })).toBe(true);
    expect(legalPublished({ LEGAL_PUBLISHED: "true" })).toBe(true);
    expect(legalPublished({ LEGAL_PUBLISHED: "false" })).toBe(false);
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


vi.mock("node:fs/promises", () => { const readFile = vi.fn(); return { default: { readFile }, readFile }; });
import { readFile } from "node:fs/promises";
const read = vi.mocked(readFile);

describe("loadLegal", () => {
  beforeEach(() => { read.mockReset(); });
  it.each(["ko", "en", "ja"])("loads the requested %s document without fallback", async locale => {
    read.mockResolvedValue(`# ${locale}`);
    expect(await loadLegal("terms", locale)).toEqual([{ kind: "h1", text: locale }]);
    expect(read).toHaveBeenCalledWith(expect.stringContaining(`terms.${locale}.md`), "utf8");
    expect(read).toHaveBeenCalledTimes(1);
  });
  it("falls back to Korean only when the requested file is missing", async () => {
    read.mockRejectedValueOnce(Object.assign(new Error("missing"), { code: "ENOENT" })).mockResolvedValueOnce("# 한국어");
    expect(await loadLegal("refund", "ja")).toEqual([{ kind: "h1", text: "한국어" }]);
    expect(read).toHaveBeenNthCalledWith(1, expect.stringContaining("refund.ja.md"), "utf8");
    expect(read).toHaveBeenNthCalledWith(2, expect.stringContaining("refund.ko.md"), "utf8");
  });
  it("does not hide other read failures", async () => {
    const error = Object.assign(new Error("denied"), { code: "EACCES" });
    read.mockRejectedValue(error);
    await expect(loadLegal("privacy", "en")).rejects.toBe(error);
    expect(read).toHaveBeenCalledTimes(1);
  });
  it("propagates a missing Korean original", async () => {
    const error = Object.assign(new Error("missing"), { code: "ENOENT" });
    read.mockRejectedValue(error);
    await expect(loadLegal("terms", "ko")).rejects.toBe(error);
    expect(read).toHaveBeenCalledTimes(1);
  });
});
