import { afterEach, describe, expect, it, vi } from "vitest";
import { operatorWebOrigin } from "./operator-host";

describe("operator web host boundary", () => {
  afterEach(() => vi.unstubAllEnvs());
  it("requires explicit configuration and one exact authority", () => {
    vi.stubEnv("ADMIN_ORIGIN", "");
    expect(operatorWebOrigin("admin.example.test")).toBeNull();
    for (const host of ["admin.example.test", "ADMIN.example.test", "admin.example.test:443"]) {
      expect(operatorWebOrigin(host, "https://admin.example.test")?.origin).toBe("https://admin.example.test");
    }
    for (const host of [null, "other.example.test", "admin.example.test:444", " admin.example.test", "admin.example.test,other.example.test"]) {
      expect(operatorWebOrigin(host, "https://admin.example.test")).toBeNull();
    }
  });
  it("rejects credentials, non-origin URLs and insecure remote configuration", () => {
    for (const raw of ["https://user@admin.example.test", "https://admin.example.test/path", "https://admin.example.test?q=x", "https://admin.example.test#token=x", "http://admin.example.test"]) {
      expect(operatorWebOrigin("admin.example.test", raw)).toBeNull();
    }
    vi.stubEnv("NODE_ENV", "production");
    expect(operatorWebOrigin("localhost:3104", "http://localhost:3104")).toBeNull();
  });
  it("does not separate realms by port alone", () => {
    for (const key of ["NEXT_PUBLIC_SITE_URL", "NEXT_PUBLIC_PUBLIC_BASE_URL", "NEXT_PUBLIC_APP_BASE_URL", "NEXT_PUBLIC_REGISTRY_BASE_URL",
      "NEXT_PUBLIC_LEGACY_APP_ORIGIN", "LEGACY_APP_ORIGIN"]) {
      vi.stubEnv(key, "https://ADMIN.example.test:444");
      expect(operatorWebOrigin("admin.example.test", "https://admin.example.test")).toBeNull();
      vi.unstubAllEnvs();
    }
  });
  it("permits explicit loopback development while keeping its port exact", () => {
    vi.stubEnv("NODE_ENV", "test");
    expect(operatorWebOrigin("localhost:3104", "http://localhost:3104")?.origin).toBe("http://localhost:3104");
    expect(operatorWebOrigin("localhost:3105", "http://localhost:3104")).toBeNull();
  });
});
