import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { ObservationDashboard } from "./ObservationDashboard";
import { observationRequest, observationEvents } from "@/lib/api/observation";
vi.mock("@/lib/api/observation", async importOriginal => ({ ...await importOriginal<typeof import("@/lib/api/observation")>(), observationRequest: vi.fn() }));
beforeAll(() => { HTMLDialogElement.prototype.showModal = vi.fn(function (this: HTMLDialogElement) { this.setAttribute("open", ""); }); });
afterEach(() => { cleanup(); vi.resetAllMocks(); });
const orgs = [{ id: "org", name: "Acme", slug: "acme", role: "owner" as const }];
const t = getDictionary("ko").dash.observation;
describe("observation settings", () => {
  it("only shows a webhook secret on creation and drops it on dismiss", async () => {
    vi.mocked(observationRequest).mockResolvedValueOnce([]).mockResolvedValueOnce({ id: "hook", url: "https://hooks.example.com", events: [...observationEvents], enabled: true, failureCount: 0, secret: "one-time-secret" });
    render(<ObservationDashboard screen="webhooks" locale="ko" orgs={orgs} t={t} />);
    fireEvent.click(await screen.findByRole("button", { name: t.create }));
    expect(screen.getByRole("dialog", { name: t.create })).toBeVisible();
    fireEvent.change(screen.getByLabelText(t.url), { target: { value: "https://hooks.example.com" } });
    fireEvent.click(screen.getByRole("button", { name: t.save }));
    expect(await screen.findByTestId("webhook-secret")).toHaveTextContent("one-time-secret");
    expect(screen.queryByRole("dialog")).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: t.dismiss }));
    expect(screen.queryByText("one-time-secret")).not.toBeInTheDocument();
    expect(screen.getByText("https://hooks.example.com", { exact: true })).toBeVisible();
  });
  it("persists email event toggles and reports success only after PUT", async () => {
    const initial = observationEvents.map(event => ({ event, email: false }));
    vi.mocked(observationRequest).mockResolvedValueOnce(initial).mockImplementationOnce(async (_locale, _path, _method, body) => (body as { preferences: typeof initial }).preferences);
    render(<ObservationDashboard screen="notifications" locale="ko" orgs={orgs} t={t} />);
    const toggle = await screen.findByLabelText(t.events["release.published"]);
    expect(toggle).not.toBeChecked(); fireEvent.click(toggle);
    fireEvent.click(screen.getByRole("button", { name: t.save }));
    await waitFor(() => expect(screen.getByRole("status")).toHaveTextContent(t.saved));
    expect(observationRequest).toHaveBeenLastCalledWith("ko", "/api/orgs/org/notifications", "PUT", { preferences: expect.arrayContaining([{ event: "release.published", email: true }]) });
  });
  it("keeps owner-only screens out of a member workspace", () => {
    render(<ObservationDashboard screen="security" locale="ko" orgs={[{ ...orgs[0], role: "member" }]} t={t} />);
    expect(screen.getByText(t.ownerOnly)).toBeVisible();
    expect(observationRequest).not.toHaveBeenCalled();
  });
});
