import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import OnboardingPage from "./page";

const mocks = vi.hoisted(() => ({
  session: vi.fn(), orgs: vi.fn(), redirect: vi.fn(),
}));
vi.mock("next/navigation", () => ({ redirect: mocks.redirect }));
vi.mock("@/lib/auth/session", () => ({ getSessionUser: mocks.session }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: mocks.orgs }));
vi.mock("@/components/OnboardingFlow", () => ({
  OnboardingFlow: ({ organizations }: { organizations: { id: string; name: string }[] }) => (
    <ul>{organizations.map((org) => <li key={org.id}>{org.name}</li>)}</ul>
  ),
}));

describe("onboarding entry trust boundary", () => {
  beforeEach(() => {
    vi.resetAllMocks();
    mocks.redirect.mockImplementation(() => { throw new Error("redirect"); });
  });

  it.each(["ko", "en", "ja"])("redirects an expired %s session before requesting organizations", async (locale) => {
    mocks.session.mockResolvedValue(null);
    await expect(OnboardingPage({ params: Promise.resolve({ locale }) })).rejects.toThrow("redirect");
    expect(mocks.redirect).toHaveBeenCalledWith(`/${locale}/login`);
    expect(mocks.orgs).not.toHaveBeenCalled();
  });

  it("does not replace an organization backend failure with an empty new-account state", async () => {
    mocks.session.mockResolvedValue({ id: "fixture-user" });
    mocks.orgs.mockRejectedValue(new Error("fixture backend unavailable"));
    await expect(OnboardingPage({ params: Promise.resolve({ locale: "en" }) }))
      .rejects.toThrow("fixture backend unavailable");
  });

  it("passes existing server organizations to resume without creating another organization", async () => {
    mocks.session.mockResolvedValue({ id: "fixture-user" });
    mocks.orgs.mockResolvedValue([{ id: "fixture-org", name: "Existing team", slug: "existing", role: "owner" }]);
    render(await OnboardingPage({ params: Promise.resolve({ locale: "en" }) }));
    expect(screen.getByText("Existing team")).toBeInTheDocument();
  });
});
