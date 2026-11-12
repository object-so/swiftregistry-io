import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { PackageBootstrapForm } from "./PackageBootstrapForm";
import { ApiError } from "@/lib/api/client";
import { getDictionary } from "@/lib/i18n";
const mocks = vi.hoisted(() => ({ post: vi.fn(), get: vi.fn() }));
vi.mock("@/lib/api/client", async original => ({
  ...await original<typeof import("@/lib/api/client")>(),
  createManagementClient: () => ({ POST: mocks.post, GET: mocks.get }),
}));
const c = getDictionary("en").dash.packageManagement.prepare;
const pkg = { id: "package-fixture", scope: "fixture", name: "network-kit", visibility: "public" as const };
const ok = (data: unknown) => Promise.resolve({ data, response: new Response(null, { status: 200 }) });
beforeEach(() => vi.clearAllMocks());
async function fill() {
  const user = userEvent.setup({ delay: null });
  await user.type(screen.getByLabelText(c.name), "network-kit");
  await user.click(screen.getByRole("button", { name: c.submit }));
  return user;
}
describe("package bootstrap", () => {
  it("shows a visible visibility label for the custom selector", () => {
    render(<PackageBootstrapForm locale="en" orgId="org-fixture" initialScope="fixture" owner />);
    expect(screen.getByText(c.visibility)).toBeVisible();
    expect(screen.getByRole("combobox", { name: c.visibility })).toHaveAccessibleName(c.visibility);
  });
  it("links a standalone owner to the canonical token route for the same organization", async () => {
    mocks.post.mockImplementation(() => ok({ ...pkg, visibility: "private" }));
    render(<PackageBootstrapForm locale="en" orgId="org-fixture" initialScope="fixture" owner />);
    await fill();
    expect(await screen.findByRole("link", { name: `${c.tokens} →` })).toHaveAttribute("href", "/en/tokens?org=org-fixture");
    expect(screen.getByRole("link", { name: `${c.packages} →` })).toHaveAttribute("href", "/en/dashboard/packages?org=org-fixture");
  });
  it("reconciles a lost response without issuing another mutation or changing actual visibility", async () => {
    mocks.post.mockRejectedValue(new TypeError("network"));
    mocks.get.mockImplementation(() => ok([pkg]));
    const onCreated = vi.fn();
    render(<PackageBootstrapForm locale="en" orgId="org-fixture" initialScope="fixture" owner onCreated={onCreated} />);
    const user = await fill();
    expect(await screen.findByRole("alert")).toHaveTextContent(c.uncertain);
    expect(screen.getByLabelText(c.name)).toBeDisabled();
    await user.click(screen.getByRole("button", { name: c.check }));
    expect(await screen.findByText(c.success)).toBeVisible();
    expect(onCreated).toHaveBeenCalledWith(pkg);
    expect(mocks.post).toHaveBeenCalledTimes(1);
    expect(mocks.post.mock.calls[0][1].body.visibility).toBe("private");
    expect(screen.getByText(/fixture.network-kit · Public/)).toBeVisible();
  });
  it.each([401, 404])("clears the draft and prevents another creation after access loss %s", async status => {
    mocks.post.mockRejectedValue(new ApiError(status, undefined));
    render(<PackageBootstrapForm locale="en" orgId="org-fixture" initialScope="fixture" owner />);
    await fill();
    expect(await screen.findByRole("alert")).toHaveTextContent(c.accessLost);
    expect(screen.getByLabelText(c.name)).toHaveValue("");
    expect(screen.getByLabelText(c.scope)).toHaveValue("");
    expect(screen.getByLabelText(c.name)).toBeDisabled();
    expect(mocks.post).toHaveBeenCalledTimes(1);
  });
  it("keeps quota and permission failures visible without silently switching to public", async () => {
    mocks.post.mockRejectedValue(new ApiError(403, undefined));
    render(<PackageBootstrapForm locale="en" orgId="org-fixture" initialScope="fixture" owner={false} />);
    await fill();
    expect(await screen.findByRole("alert")).toHaveTextContent(c.error);
    expect(screen.getByRole("combobox", { name: c.visibility })).toHaveTextContent("Private");
    expect(mocks.post).toHaveBeenCalledTimes(1);
    expect(mocks.get).not.toHaveBeenCalled();
  });
});
