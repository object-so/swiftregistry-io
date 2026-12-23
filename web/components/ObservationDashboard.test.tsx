import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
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

const hooks = ["a", "b"].map(id => ({
  id, url: "https://example.test/" + id.repeat(100), events: [], enabled: true, failureCount: 0,
}));
const row = { id: "delivery", event: "first-event", status: "failed", attempts: 1 };

async function deliveryButtons() {
  vi.mocked(observationRequest).mockResolvedValueOnce(hooks);
  render(<ObservationDashboard screen="webhooks" locale="ko" orgs={orgs} t={t} />);
  return screen.findAllByRole("button", { name: t.deliveries });
}

it("clears history only when its webhook is deleted", async () => {
  const [first] = await deliveryButtons();
  vi.mocked(observationRequest).mockResolvedValueOnce([row]);
  fireEvent.click(first);
  await screen.findByText(/first-event/);
  fireEvent.click(screen.getAllByRole("button", { name: t.remove })[1]);
  await waitFor(() => expect(screen.queryByText(hooks[1].url)).toBeNull());
  expect(screen.getByText(/first-event/)).toBeVisible();
  fireEvent.click(screen.getByRole("button", { name: t.remove }));
  await waitFor(() => expect(screen.queryByText(hooks[0].url)).toBeNull());
  expect(screen.queryByText(/first-event/)).toBeNull();
});

it("clears previous deliveries before a failed lookup", async () => {
  const [first, second] = await deliveryButtons();
  vi.mocked(observationRequest).mockResolvedValueOnce([row]).mockRejectedValueOnce(new Error());
  fireEvent.click(first);
  await screen.findByText(/first-event/);
  fireEvent.click(second);
  expect(screen.queryByText(/first-event/)).toBeNull();
  await screen.findByRole("alert");
  expect(screen.queryByText(/first-event/)).toBeNull();
});

it("keeps the latest delivery URL and rows after a late response", async () => {
  const [first, second] = await deliveryButtons();
  let finish!: (rows: typeof row[]) => void;
  vi.mocked(observationRequest).mockReturnValueOnce(new Promise(resolve => { finish = resolve; }))
    .mockResolvedValueOnce([{ ...row, event: "second-event" }]);
  fireEvent.click(first);
  expect(second).toBeEnabled();
  fireEvent.click(second);
  await screen.findByText(/second-event/);
  await act(async () => finish([row]));
  expect(screen.getByRole("heading", { name: /bbbb/ })).toHaveTextContent(hooks[1].url);
  expect(screen.getByText(/second-event/)).toBeVisible();
  expect(screen.queryByText(/first-event/)).toBeNull();
});
