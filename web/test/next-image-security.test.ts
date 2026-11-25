// @vitest-environment node
import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { detectContentType } from "next/dist/server/image-optimizer/detect-content-type";

describe("Next image signature security", () => {
  for (const brand of ["avif", "heic"]) {
    it(`recognizes SVG behind an invalid ${brand} file-type box`, async () => {
      const image = Buffer.from(`<!--ftyp${brand}--><svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"><rect width="2" height="2"/></svg>`);
      expect(await detectContentType(image)).toBe("image/svg+xml");
    });
  }

  it("preserves PNG detection for the shipped brand symbol", async () => {
    const image = readFileSync(new URL("../public/brand/swift-registry-symbol.png", import.meta.url));
    expect(await detectContentType(image)).toBe("image/png");
  });

  it("recognizes a structurally valid AVIF file-type box", async () => {
    const box = Buffer.concat([Buffer.from([0, 0, 0, 24]), Buffer.from("ftypavif"), Buffer.alloc(4), Buffer.from("avifmif1")]);
    expect(await detectContentType(box)).toBe("image/avif");
  });
});
