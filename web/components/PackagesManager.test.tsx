import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { VisibilityDialog } from "./PackagesManager";
beforeAll(() => { HTMLDialogElement.prototype.showModal = vi.fn(function (this: HTMLDialogElement) { this.setAttribute("open", ""); }); });
afterEach(cleanup);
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
