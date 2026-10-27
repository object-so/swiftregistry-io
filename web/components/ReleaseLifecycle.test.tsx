import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { ReleaseLifecycle } from "./ReleaseLifecycle";
const { get, patch } = vi.hoisted(() => ({ get: vi.fn(), patch: vi.fn() }));
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ GET: get, PATCH: patch }) }));
const state = { scope: "acme", name: "kit", version: "1.0.0", isYanked: false };
const result = (data: unknown, status = 200) => ({ data, response: { ok: status < 400, status } });
beforeEach(() => {
  vi.clearAllMocks();
  get.mockResolvedValue(result(state));
  patch.mockResolvedValue(result({ ...state, isYanked: true }));
});
async function load() {
  fireEvent.change(screen.getByLabelText("릴리스 scope"), { target: { value: "acme" } });
  fireEvent.change(screen.getByLabelText("릴리스 패키지"), { target: { value: "kit" } });
  fireEvent.change(screen.getByLabelText("릴리스 버전"), { target: { value: "1.0.0" } });
  fireEvent.click(screen.getByRole("button", { name: "릴리스 조회" }));
  await screen.findByRole("button", { name: "릴리스 철회" });
}
function mount(owner = true) {
  render(<ReleaseLifecycle orgID="org1" owner={owner} locale="ko" labels={getDictionary("ko").signingUI} />);
}
it("yanks the loaded coordinates and shows the server state", async () => {
  mount(); await load();
  fireEvent.click(screen.getByRole("button", { name: "릴리스 철회" }));
  await waitFor(() => expect(patch).toHaveBeenCalledWith("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}", {
    params: { path: { id: "org1", scope: "acme", name: "kit", version: "1.0.0" } }, body: { isYanked: true },
  }));
  expect(await screen.findByRole("button", { name: "릴리스 복원" })).toBeEnabled();
});
it("does not offer mutation or fetch to a member", () => {
  mount(false);
  expect(screen.getByRole("button", { name: "릴리스 조회" })).toBeDisabled();
  expect(get).not.toHaveBeenCalled(); expect(patch).not.toHaveBeenCalled();
});
it("drops the loaded target on lookup failure and never echoes response detail", async () => {
  mount(); await load();
  get.mockResolvedValue(result({ detail: "secret signed URL" }, 404));
  fireEvent.click(screen.getByRole("button", { name: "릴리스 조회" }));
  await screen.findByRole("alert");
  expect(screen.queryByRole("button", { name: "릴리스 철회" })).not.toBeInTheDocument();
  expect(document.body.innerHTML).not.toContain("secret signed URL");
});
it("restores a yanked release using the canonical server coordinates", async () => {
  get.mockResolvedValue(result({ ...state, scope: "canonical", isYanked: true }));
  patch.mockResolvedValue(result({ ...state, scope: "canonical", isYanked: false }));
  mount();
  fireEvent.change(screen.getByLabelText("릴리스 scope"), { target: { value: "alias" } });
  fireEvent.change(screen.getByLabelText("릴리스 패키지"), { target: { value: "kit" } });
  fireEvent.change(screen.getByLabelText("릴리스 버전"), { target: { value: "1.0.0" } });
  fireEvent.click(screen.getByRole("button", { name: "릴리스 조회" }));
  fireEvent.click(await screen.findByRole("button", { name: "릴리스 복원" }));
  await waitFor(() => expect(patch).toHaveBeenCalledWith("/api/orgs/{id}/packages/{scope}/{name}/releases/{version}", {
    params: { path: { id: "org1", scope: "canonical", name: "kit", version: "1.0.0" } }, body: { isYanked: false },
  }));
  await screen.findByRole("button", { name: "릴리스 철회" });
});
it("invalidates the loaded target after a failed mutation", async () => {
  mount(); await load();
  patch.mockRejectedValue(new Error("secret"));
  fireEvent.click(screen.getByRole("button", { name: "릴리스 철회" }));
  await screen.findByRole("alert");
  expect(screen.queryByRole("button", { name: "릴리스 철회" })).not.toBeInTheDocument();
  expect(document.body.innerHTML).not.toContain("secret");
});
