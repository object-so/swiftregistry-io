import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { OnboardingFlow } from "./OnboardingFlow";
import { getDictionary } from "@/lib/i18n";
import { ApiError } from "@/lib/api/client";

const mocks = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn(), push: vi.fn(), refresh: vi.fn() }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: mocks.push, refresh: mocks.refresh }) }));
vi.mock("@/lib/api/client", async (original) => ({
  ...await original<typeof import("@/lib/api/client")>(),
  createManagementClient: () => ({ GET: mocks.get, POST: mocks.post }),
}));
const org = { id: "org-fixture", name: "Fixture team", slug: "fixture", role: "owner" as const };
const t = getDictionary("en");
function ok(data: unknown) { return Promise.resolve({ data, response: new Response(null, { status: 200 }) }); }

beforeEach(() => {
  vi.clearAllMocks();
  mocks.get.mockImplementation((path) => ok(path.endsWith("/scopes") ? [{ name: "fixture" }] : []));
});

describe("onboarding flow", () => {
  it("does not reserve scope or create an API token while moving through local steps", async () => {
    const user = userEvent.setup({ delay: null });
    render(<OnboardingFlow locale="en" organizations={[]} />);
    expect(screen.getByRole("radio", { name: /^Import packages from GitHub/ })).toBeDisabled();
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.onboarding.scopeNameLabel));
    await user.paste("my-team");
    expect(screen.getByText(t.onboarding.scopePending)).toBeVisible();
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    expect(screen.getByLabelText(t.dash.create.slug)).toHaveValue("my-team");
    expect(mocks.post).not.toHaveBeenCalled();
    expect(mocks.get).not.toHaveBeenCalled();
  });

  it("rejects invalid scope without presenting it as available", async () => {
    const user = userEvent.setup({ delay: null });
    render(<OnboardingFlow locale="en" organizations={[]} />);
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.onboarding.scopeNameLabel));
    await user.paste("team--invalid");
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    expect(screen.getByRole("alert")).toHaveTextContent(t.dash.create.errSlug);
    expect(mocks.post).not.toHaveBeenCalled();
  });

  it("resumes only an owner organization and loads real metadata without issuing a token", async () => {
    const user = userEvent.setup({ delay: null });
    render(<OnboardingFlow locale="en" organizations={[org, { ...org, id: "other", name: "Member team", role: "member" }]} />);
    expect(screen.queryByRole("button", { name: /Member team/ })).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: /Fixture team/ }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    expect(screen.queryByText(t.dash.create.noScopeBody)).not.toBeInTheDocument();
    expect(mocks.get).toHaveBeenCalledTimes(3);
    expect(mocks.get.mock.calls.map(([path]) => path)).toEqual([
      "/api/orgs/{id}/scopes", "/api/orgs/{id}/tokens", "/api/orgs/{id}/packages",
    ]);
    expect(mocks.post).not.toHaveBeenCalled();
    expect(screen.queryByText(/Published!/)).not.toBeInTheDocument();
  });

  it("refreshes token package choices without losing the entered token name", async () => {
    const user = userEvent.setup({ delay: null });
    render(<OnboardingFlow locale="en" organizations={[org]} />);
    await user.click(screen.getByRole("button", { name: /Fixture team/ }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    await user.type(screen.getByRole("textbox", { name: t.tokens.nameLabel }), "prepared-token");
    mocks.get.mockImplementation((path) => ok(path.endsWith("/packages")
      ? [{ id: "package-fixture", scope: "fixture", name: "kit", visibility: "private" }] : []));
    await user.click(screen.getByRole("button", { name: t.onboarding.check }));
    expect(await screen.findByRole("checkbox", { name: "fixture.kit" })).toBeVisible();
    expect(screen.getByRole("textbox", { name: t.tokens.nameLabel })).toHaveValue("prepared-token");
    expect(mocks.post).not.toHaveBeenCalled();
  });

  it("keeps a failed resume visible and retries reads instead of another create", async () => {
    const user = userEvent.setup({ delay: null });
    mocks.get.mockRejectedValueOnce(new ApiError(503, undefined));
    render(<OnboardingFlow locale="en" organizations={[org]} />);
    await user.click(screen.getByRole("button", { name: /Fixture team/ }));
    expect(await screen.findByRole("alert")).toHaveTextContent(t.tokens.errServer);
    await user.click(screen.getByRole("button", { name: t.onboarding.check }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    expect(mocks.post).not.toHaveBeenCalled();
  });

  it("resumes the chosen owner organization among several and focuses the new step", async () => {
    const user = userEvent.setup({ delay: null });
    const second = { ...org, id: "second-org", name: "Second team", slug: "second" };
    render(<OnboardingFlow locale="en" organizations={[org, second]} />);
    await user.click(screen.getByRole("button", { name: /Second team/ }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    expect(mocks.get).toHaveBeenCalledWith("/api/orgs/{id}/packages", { params: { path: { id: "second-org" } } });
    expect(screen.getByRole("heading", { name: t.onboarding.pubTitle })).toHaveFocus();
    expect(mocks.post).not.toHaveBeenCalled();
  });

  it("redirects an expired session during resume", async () => {
    const user = userEvent.setup({ delay: null });
    mocks.get.mockRejectedValueOnce(new ApiError(401, undefined));
    render(<OnboardingFlow locale="ja" organizations={[org]} />);
    await user.click(screen.getByRole("button", { name: /Fixture team/ }));
    await waitFor(() => expect(mocks.push).toHaveBeenCalledWith("/ja/login"));
  });
  it("creates the requested organization then uses its returned ID without an automatic token POST", async () => {
    const user = userEvent.setup({ delay: null });
    mocks.post.mockImplementation(() => ok({ id: "created-id", name: "New team", slug: "new-team" }));
    render(<OnboardingFlow locale="en" organizations={[]} />);
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.onboarding.scopeNameLabel));
    await user.paste("new-team");
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.dash.create.orgName));
    await user.paste("New team");
    await user.click(screen.getByRole("button", { name: t.dash.create.submit }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    expect(mocks.post).toHaveBeenCalledExactlyOnceWith("/api/orgs", { body: { name: "New team", slug: "new-team", claimScope: true } });
    expect(mocks.get).toHaveBeenCalledWith("/api/orgs/{id}/tokens", { params: { path: { id: "created-id" } } });
  });

  it("reconciles a lost create response by owner slug before displaying publish preparation", async () => {
    const user = userEvent.setup({ delay: null });
    mocks.post.mockRejectedValue(new TypeError("fixture network response lost"));
    mocks.get.mockImplementation((path) => ok(path === "/api/orgs" ? [org] : path.endsWith("/scopes") ? [{ name: "fixture" }] : []));
    render(<OnboardingFlow locale="en" organizations={[]} />);
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.onboarding.scopeNameLabel));
    await user.paste("fixture");
    await user.click(screen.getByRole("button", { name: t.onboarding.onbContinue }));
    await user.click(screen.getByLabelText(t.dash.create.orgName));
    await user.paste("Fixture team");
    await user.click(screen.getByRole("button", { name: t.dash.create.submit }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    expect(mocks.post).toHaveBeenCalledTimes(1);
    expect(mocks.get).toHaveBeenCalledWith("/api/orgs");
  });

  it("prepares the first package before explicitly issuing a publish token", async () => {
    const user = userEvent.setup({ delay: null });
    let prepared: { id: string; scope: string; name: string; visibility: "public" } | null = null;
    mocks.get.mockImplementation((path) => ok(path.endsWith("/scopes") ? [{ name: "fixture" }]
      : path.endsWith("/packages") && prepared ? [prepared] : []));
    mocks.post.mockImplementation((path, options) => {
      expect(options.params.path.id).toBe(org.id);
      if (path.endsWith("/packages")) {
        expect(options.body).toEqual({ scope: "fixture", name: "network-kit", visibility: "public" });
        prepared = { id: "00000000-0000-0000-0000-000000000101", ...options.body };
        return Promise.resolve({ data: prepared, response: new Response(null, { status: 201 }) });
      }
      expect(path).toBe("/api/orgs/{id}/tokens");
      expect(options.body).toEqual({ name: "prepared-token", scopes: ["package:read", "package:publish"],
        packages: [{ packageID: prepared!.id, permission: "publish" }] });
      return Promise.resolve({ data: { id: "token-fixture", name: "prepared-token", token: "synthetic-first-package-token",
        scopes: options.body.scopes, packages: options.body.packages }, response: new Response(null, { status: 201 }) });
    });
    render(<OnboardingFlow locale="en" organizations={[org]} />);
    await user.click(screen.getByRole("button", { name: /Fixture team/ }));
    expect(await screen.findByText(t.onboarding.noPackages)).toBeVisible();
    await user.type(screen.getByRole("textbox", { name: t.tokens.nameLabel }), "prepared-token");
    expect(screen.getByRole("button", { name: t.tokens.create })).toBeDisabled();
    const form = await screen.findByRole("form", { name: "Create a package" });
    expect(within(form).getByRole("textbox", { name: "Scope" })).toHaveValue("fixture");
    await user.type(within(form).getByRole("textbox", { name: "Package name" }), "network-kit");
    await user.click(within(form).getByRole("combobox", { name: "Visibility" }));
    await user.click(screen.getByRole("option", { name: "Public" }));
    await user.click(within(form).getByRole("button", { name: "Create package" }));
    const choice = await screen.findByRole("checkbox", { name: "fixture.network-kit" });
    expect(mocks.post).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("textbox", { name: t.tokens.nameLabel })).toHaveValue("prepared-token");
    await user.click(choice);
    await user.click(screen.getByRole("combobox", { name: `${t.tokens.packageAccess}: fixture.network-kit` }));
    await user.click(screen.getByRole("option", { name: t.tokens.publish }));
    await user.click(screen.getByRole("button", { name: t.tokens.create }));
    expect(await screen.findByText("synthetic-first-package-token")).toBeVisible();
    expect(mocks.post).toHaveBeenCalledTimes(2);
    expect(screen.getByText(/swift package-registry publish fixture\.network-kit 1\.0\.0/)).toBeVisible();
  });

});
