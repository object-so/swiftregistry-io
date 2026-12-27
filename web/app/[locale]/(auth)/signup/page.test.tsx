import { render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("@/components/AuthForm", () => ({ AuthForm: () => <form aria-label="signup" /> }));

import { getDictionary } from "@/lib/i18n";
import SignupPage from "./page";

describe.each(["ko", "en", "ja"])("signup page (%s)", locale => {
  const t = getDictionary(locale).auth;
  afterEach(() => { vi.unstubAllEnvs(); });

  it("explains that signup is closed and offers no form", async () => {
    vi.stubEnv("NODE_ENV", "production");
    vi.stubEnv("SIGNUP_ENABLED", "false");
    render(await SignupPage({ params: Promise.resolve({ locale }) }));
    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(t.signupTitle);
    expect(screen.getByRole("status")).toHaveTextContent(t.signupClosed);
    expect(screen.queryByRole("form")).toBeNull();
  });

  it("shows the form when signup is enabled", async () => {
    vi.stubEnv("SIGNUP_ENABLED", "true");
    render(await SignupPage({ params: Promise.resolve({ locale }) }));
    expect(screen.getByRole("form", { name: "signup" })).toBeInTheDocument();
    expect(screen.queryByText(t.signupClosed)).toBeNull();
  });
});
