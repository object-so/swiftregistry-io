import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { PackagesManager, VisibilityDialog } from "./PackagesManager";
import { dashboardRequest } from "@/lib/api/dashboard-signing";
import { ApiError } from "@/lib/api/client";
vi.mock("@/lib/api/dashboard-signing", () => ({ dashboardRequest: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn(async () => []) }));
beforeAll(() => { HTMLDialogElement.prototype.showModal = vi.fn(function (this: HTMLDialogElement) { this.setAttribute("open", ""); }); });
afterEach(() => { cleanup(); vi.mocked(dashboardRequest).mockReset(); });
describe("package visibility confirmation", () => {
  it("requires the exact name and blocks submission while saving", () => {
    const t = getDictionary("ko").dash.packageManagement;
    const confirm = vi.fn(), cancel = vi.fn();
    const { rerender } = render(<VisibilityDialog identity="acme.kit" t={t} pending={false} onCancel={cancel} onConfirm={confirm} />);
    const input = screen.getByLabelText(t.confirmName), button = screen.getByRole("button", { name: t.confirm });
    for (const name of ["", "acme.wrong", "Acme.kit", "acme.kit "]) {
      fireEvent.change(input, { target: { value: name } });
      expect(button).toBeDisabled();
    }
    fireEvent.change(input, { target: { value: "acme.kit" } });
    expect(button).toBeEnabled(); fireEvent.click(button);
    expect(confirm).toHaveBeenCalledWith("acme.kit");
    rerender(<VisibilityDialog identity="acme.kit" t={t} pending onCancel={cancel} onConfirm={confirm} />);
    expect(button).toBeDisabled();
    expect(screen.getByRole("button", { name: t.cancel })).toBeDisabled();
  });
});

describe("package access loss", () => {
  for (const status of [401, 404]) it(`clears private details after a ${status} mutation response`, async () => {
    const t = getDictionary("en").dash.packageManagement;
    vi.mocked(dashboardRequest).mockResolvedValueOnce({ scope: "access", name: "private-kit", visibility: "private", versions: [{ version: "1.0.0", signed: true, isYanked: false }] })
      .mockRejectedValueOnce(new ApiError(status, undefined));
    render(<PackagesManager locale="en" t={t} orgs={[{ id: "org-a", name: "Access", slug: "access", role: "owner" }]} target={{ scope: "access", name: "private-kit" }} />);
    await screen.findByRole("heading", { name: "access.private-kit" });
    fireEvent.click(screen.getByRole("button", { name: t.changeVisibility }));
    fireEvent.change(screen.getByLabelText(t.confirmName), { target: { value: "access.private-kit" } });
    fireEvent.click(screen.getByRole("button", { name: t.confirm }));
    await waitFor(() => expect(screen.queryByRole("heading", { name: "access.private-kit" })).not.toBeInTheDocument());
    expect(screen.queryByRole("link", { name: "1.0.0" })).not.toBeInTheDocument();
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    expect(screen.getByRole("alert")).toHaveTextContent(t.error);
    expect(dashboardRequest).toHaveBeenCalledTimes(2);
  });
});
