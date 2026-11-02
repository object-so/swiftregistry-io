import { describe, expect, it } from "vitest";
import { decodeBase64URL, encodeBase64URL, loginReturnPath } from "./passkeys";

describe("WebAuthn browser serialization and invitation return", () => {
  it("preserves binary credential IDs including URL-unsafe bytes", () => {
    const bytes = Uint8Array.from([0, 1, 254, 255, 128]);
    const encoded = encodeBase64URL(bytes.buffer);
    expect(encoded).not.toMatch(/[+/=]/);
    expect(new Uint8Array(decodeBase64URL(encoded))).toEqual(bytes);
  });
  it("permits only a localized invitation fragment return", () => {
    expect(loginReturnPath("ko", "/ko/invite", "#token=fixture")).toBe("/ko/invite#token=fixture");
    expect(loginReturnPath("ko", "/ko/invite", "#token=invalid%2Ftoken")).toBe("/ko/dashboard");
    for (const path of ["https://evil.test", "//evil.test", "/en/invite#token=fixture", "/ko/invite?next=https://evil.test"]) {
      expect(loginReturnPath("ko", path, "#token=fixture")).toBe("/ko/dashboard");
    }
  });
});
