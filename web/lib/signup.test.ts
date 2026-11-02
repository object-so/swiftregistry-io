import { describe, expect, it } from "vitest";
import { signupEnabled } from "./signup";

describe("signupEnabled", () => {
  it("closes production unless explicitly enabled", () => {
    expect(signupEnabled({ NODE_ENV: "production" })).toBe(false);
    expect(signupEnabled({ NODE_ENV: "production", SIGNUP_ENABLED: "1" })).toBe(false);
    expect(signupEnabled({ NODE_ENV: "production", SIGNUP_ENABLED: "true" })).toBe(true);
  });

  it("keeps development open unless disabled", () => {
    expect(signupEnabled({ NODE_ENV: "development" })).toBe(true);
    expect(signupEnabled({ NODE_ENV: "test", SIGNUP_ENABLED: "false" })).toBe(false);
  });
});
