import userEvent from "@testing-library/user-event";
import { PackageBootstrapForm } from "./PackageBootstrapForm";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { ReactNode } from "react";
import { afterAll, beforeAll, beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { observationEvents, observationRequest } from "@/lib/api/observation";
import { dashboardRequest } from "@/lib/api/dashboard-signing";
import { ObservationDashboard } from "./ObservationDashboard";
import { PackagesManager } from "./PackagesManager";
import { OrganizationDraftContext } from "./OrganizationDraft";

vi.mock("@/lib/api/observation", async original => ({ ...await original<typeof import("@/lib/api/observation")>(), observationRequest: vi.fn() }));
vi.mock("@/lib/api/dashboard-signing", async original => ({ ...await original<typeof import("@/lib/api/dashboard-signing")>(), dashboardRequest: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn(async () => []) }));

const originalShow = Object.getOwnPropertyDescriptor(HTMLDialogElement.prototype, "showModal");
beforeAll(() => Object.defineProperty(HTMLDialogElement.prototype, "showModal", { configurable: true, value(this: HTMLDialogElement) { this.setAttribute("open", ""); } }));
afterAll(() => {
  if (originalShow) Object.defineProperty(HTMLDialogElement.prototype, "showModal", originalShow);
  else Reflect.deleteProperty(HTMLDialogElement.prototype, "showModal");
});
beforeEach(() => { vi.resetAllMocks(); });

const org = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const dictionary = getDictionary("en");
const t = dictionary.dash.observation;
const packages = dictionary.dash.packageManagement;
const detail = { scope: "fixture", name: "kit", visibility: "private", versions: [] };

function renderGuarded(children: ReactNode) {
  const active = new Set<string>();
  const register = (id: string, dirty: boolean) => { if (dirty) active.add(id); else active.delete(id); };
  return { ...render(<OrganizationDraftContext.Provider value={register}>{children}</OrganizationDraftContext.Provider>), active };
}

it("P2-D-FORMS protects notification changes until their original-organization PUT completes", async () => {
  const initial = observationEvents.map(event => ({ event, email: false }));
  const changed = initial.map(row => ({ ...row, email: row.event === "release.published" }));
  vi.mocked(observationRequest).mockResolvedValueOnce(initial).mockResolvedValueOnce(changed);
  const view = renderGuarded(<ObservationDashboard screen="notifications" locale="en" orgs={[org]} initialOrg={org.id} t={t} />);
  const toggle = await screen.findByRole("checkbox", { name: t.events["release.published"] });
  expect(view.active.size).toBe(0);
  fireEvent.click(toggle);
  expect(view.active.size).toBeGreaterThan(0);
  fireEvent.click(screen.getByRole("button", { name: t.save }));
  await screen.findByText(t.saved);
  await waitFor(() => expect(view.active.size).toBe(0));
  expect(observationRequest).toHaveBeenLastCalledWith("en", `/api/orgs/${org.id}/notifications`, "PUT", { preferences: expect.arrayContaining([{ event: "release.published", email: true }]) });
});

it("P2-D-FORMS protects one-time webhook material until explicitly dismissed", async () => {
  vi.mocked(observationRequest).mockResolvedValueOnce([]).mockResolvedValueOnce({
    id: "fixture-hook", url: "https://hooks.fixture.invalid/events", events: [...observationEvents], enabled: true, failureCount: 0, secret: "fixture-one-time-webhook-secret",
  });
  const view = renderGuarded(<ObservationDashboard screen="webhooks" locale="en" orgs={[org]} initialOrg={org.id} t={t} />);
  fireEvent.click(await screen.findByRole("button", { name: t.create }));
  fireEvent.change(screen.getByLabelText(t.url), { target: { value: "https://hooks.fixture.invalid/events" } });
  fireEvent.click(within(screen.getByRole("dialog", { name: t.create })).getByRole("button", { name: t.save }));
  await screen.findByTestId("webhook-secret");
  expect(view.active.size).toBeGreaterThan(0);
  fireEvent.click(screen.getByRole("button", { name: t.dismiss }));
  await waitFor(() => expect(view.active.size).toBe(0));
  expect(screen.queryByText("fixture-one-time-webhook-secret")).not.toBeInTheDocument();
});

it("P2-D-FORMS releases a webhook draft on explicit cancellation without writing", async () => {
  vi.mocked(observationRequest).mockResolvedValueOnce([]);
  const view = renderGuarded(<ObservationDashboard screen="webhooks" locale="en" orgs={[org]} initialOrg={org.id} t={t} />);
  fireEvent.click(await screen.findByRole("button", { name: t.create }));
  fireEvent.change(screen.getByLabelText(t.url), { target: { value: "https://hooks.fixture.invalid/draft" } });
  expect(view.active.size).toBeGreaterThan(0);
  fireEvent.click(within(screen.getByRole("dialog", { name: t.create })).getByRole("button", { name: t.cancel }));
  expect(view.active.size).toBe(0);
  expect(observationRequest).toHaveBeenCalledTimes(1);
});

it("P2-D-FORMS releases a package visibility draft when its dialog is cancelled", async () => {
  vi.mocked(dashboardRequest).mockResolvedValueOnce(detail);
  const view = renderGuarded(<PackagesManager locale="en" orgs={[org]} initialOrg={org.id} t={packages} target={{ scope: "fixture", name: "kit" }} />);
  fireEvent.click(await screen.findByRole("button", { name: packages.changeVisibility }));
  fireEvent.change(screen.getByLabelText(packages.confirmName), { target: { value: "fixture.kit" } });
  expect(view.active.size).toBeGreaterThan(0);
  fireEvent.click(within(screen.getByRole("dialog", { name: packages.changeVisibility })).getByRole("button", { name: packages.cancel }));
  expect(view.active.size).toBe(0);
  expect(dashboardRequest).toHaveBeenCalledTimes(1);
});

it("P2-D-FORMS keeps a pending visibility mutation bound to its original organization", async () => {
  let finish!: (value: unknown) => void;
  vi.mocked(dashboardRequest).mockResolvedValueOnce(detail).mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  const view = renderGuarded(<PackagesManager locale="en" orgs={[org]} initialOrg={org.id} t={packages} target={{ scope: "fixture", name: "kit" }} />);
  fireEvent.click(await screen.findByRole("button", { name: packages.changeVisibility }));
  fireEvent.change(screen.getByLabelText(packages.confirmName), { target: { value: "fixture.kit" } });
  fireEvent.click(within(screen.getByRole("dialog", { name: packages.changeVisibility })).getByRole("button", { name: packages.confirm }));
  expect(view.active.size).toBeGreaterThan(0);
  expect(dashboardRequest).toHaveBeenLastCalledWith("en", `/api/orgs/${org.id}/packages/fixture/kit/visibility`, { visibility: "public", confirmName: "fixture.kit" }, "PATCH");
  await act(async () => { finish({ ...detail, visibility: "public" }); });
  await waitFor(() => expect(screen.queryByRole("dialog")).not.toBeInTheDocument());
  expect(view.active.size).toBe(0);
});

it("protects a visibility-only package draft", async () => {
  const user = userEvent.setup();
  const view = renderGuarded(<PackageBootstrapForm locale="en" orgId={org.id} initialScope="fixture" owner />);
  for (const value of ["public", "private"] as const) {
    await user.click(screen.getByRole("combobox", { name: packages.prepare.visibility }));
    await user.click(screen.getByRole("option", { name: packages[value] }));
    expect(view.active.size).toBe(value === "public" ? 1 : 0);
  }
});
