import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import ko from "@/messages/ko.json";
import { SocialLogin } from "./SocialLogin";

const { request } = vi.hoisted(() => ({ request: vi.fn() }));
vi.mock("@/lib/api/account", () => ({ accountRequest: request }));
const labels = ko.auth.social, origin = "https://console.fixture.invalid";
function authorization() {
  const url = new URL("https://github.com/login/oauth/authorize");
  url.search = new URLSearchParams({ client_id: "fixture-client", redirect_uri: origin + "/api/auth/social/github/callback",
    response_type: "code", scope: "read:user user:email", state: "fixture-state", code_challenge: "c".repeat(43), code_challenge_method: "S256" }).toString();
  return { authorizationURL: url.toString() };
}

describe("social login presentation and navigation", () => {
  let assign: ReturnType<typeof vi.fn>;
  beforeEach(() => {
    request.mockReset(); assign = vi.fn();
    vi.stubGlobal("location", Object.assign(new URL(origin + "/ko/login?next=%2Fko%2Finvite#token=fixture_invitation"), { assign }));
  });
  afterEach(() => { vi.unstubAllGlobals(); });

  it("does not invent a provider when capabilities are empty", async () => {
    request.mockResolvedValue({ providers: [] });
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={vi.fn()} />);
    await waitFor(() => expect(request).toHaveBeenCalled());
    await act(async () => {});
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
  });

  it("shows only the enabled provider and handles malformed capabilities safely", async () => {
    request.mockResolvedValue({ providers: ["google"] });
    const view = render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={vi.fn()} />);
    expect(await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "Google") })).toBeEnabled();
    expect(screen.queryByText("GitHub")).not.toBeInTheDocument();
    view.unmount(); request.mockResolvedValue({ providers: ["operator"] });
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={vi.fn()} />);
    expect(await screen.findByRole("status")).toHaveTextContent(labels.unavailable);
    expect(screen.queryByRole("button")).not.toBeInTheDocument();
  });

  it("sends the invitation through the start body and navigates only to the validated provider", async () => {
    request.mockImplementation((_locale, path) => Promise.resolve(path.endsWith("/providers") ? { providers: ["github"] } : authorization()));
    const pending = vi.fn();
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={pending} />);
    fireEvent.click(await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "GitHub") }));
    await waitFor(() => expect(assign).toHaveBeenCalledWith(authorization().authorizationURL));
    expect(request).toHaveBeenCalledWith("ko", "/api/auth/social/github/start", "POST", { locale: "ko", returnTo: "/ko/invite#token=fixture_invitation" });
    expect(authorization().authorizationURL).not.toContain("fixture_invitation");
    expect(pending).toHaveBeenCalledWith(true);
  });

  it("does not navigate to a malformed or credential-leaking response", async () => {
    request.mockImplementation((_locale, path) => Promise.resolve(path.endsWith("/providers") ? { providers: ["github"] } : { authorizationURL: "javascript:fixture-secret" }));
    const pending = vi.fn();
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={pending} />);
    fireEvent.click(await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "GitHub") }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.failed);
    expect(assign).not.toHaveBeenCalled(); expect(pending).toHaveBeenLastCalledWith(false);
    expect(screen.queryByText(/fixture-secret/)).not.toBeInTheDocument();
  });

  it("does not submit a second start while the first is pending", async () => {
    let complete!: (value: unknown) => void;
    const response = new Promise(resolve => { complete = resolve; });
    request.mockImplementation((_locale, path) => path.endsWith("/providers") ? Promise.resolve({ providers: ["github"] }) : response);
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={vi.fn()} />);
    const button = await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "GitHub") });
    fireEvent.click(button); fireEvent.click(button);
    expect(request.mock.calls.filter(call => call[1].endsWith("/start"))).toHaveLength(1);
    await act(async () => { complete(authorization()); });
    expect(assign).toHaveBeenCalledTimes(1);
  });

  it("ignores a late response after leaving the component", async () => {
    let complete!: (value: unknown) => void;
    const response = new Promise(resolve => { complete = resolve; });
    request.mockImplementation((_locale, path) => path.endsWith("/providers") ? Promise.resolve({ providers: ["github"] }) : response);
    const view = render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={vi.fn()} />);
    fireEvent.click(await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "GitHub") }));
    view.unmount(); await act(async () => { complete(authorization()); });
    expect(assign).not.toHaveBeenCalled();
  });

  it("restores retry controls after a cached browser-back and ignores the old request", async () => {
    let complete!: (value: unknown) => void;
    const response = new Promise(resolve => { complete = resolve; });
    request.mockImplementation((_locale, path) => path.endsWith("/providers") ? Promise.resolve({ providers: ["github"] }) : response);
    const pending = vi.fn();
    render(<SocialLogin locale="ko" labels={labels} pending={false} onPending={pending} />);
    fireEvent.click(await screen.findByRole("button", { name: labels.continueWith.replace("{provider}", "GitHub") }));
    const event = new Event("pageshow"); Object.defineProperty(event, "persisted", { value: true });
    act(() => { window.dispatchEvent(event); });
    expect(screen.getByRole("status")).toHaveTextContent(labels.canceled);
    expect(pending).toHaveBeenLastCalledWith(false);
    await act(async () => { complete(authorization()); });
    expect(assign).not.toHaveBeenCalled();
  });
});
