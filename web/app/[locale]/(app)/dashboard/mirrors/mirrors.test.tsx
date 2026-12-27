import { fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { mockMirrorReport, mockMirrors } from "@/lib/api/mock";
import { authenticatedGet } from "@/lib/auth/session";
import { MirrorReportPanel } from "@/components/MirrorReportPanel";
import MirrorsPage from "./page";

const organizationID = "00000000-0000-0000-0000-0000000000a1";
const post = vi.hoisted(() => vi.fn());

vi.mock("next/navigation", () => ({ redirect: vi.fn() }));
vi.mock("@/lib/auth/session", () => ({
  getSessionUser: vi.fn(async () => ({ user: { id: "u1" }, memberships: [] })),
  authenticatedGet: vi.fn(),
}));
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ POST: post }) }));
vi.mock("@/lib/api/orgs", () => ({ getMyOrgs: vi.fn(async () => [
  { id: organizationID, name: "Acme", slug: "acme", role: "owner" },
]) }));

beforeEach(() => { post.mockReset(); vi.mocked(authenticatedGet).mockReset(); });

async function renderPage(locale: string) {
  render(await MirrorsPage({
    params: Promise.resolve({ locale }),
    searchParams: Promise.resolve({ org: organizationID }),
  }));
}

describe("MirrorsPage", () => {
  it.each(locales)("%s renders the selected organization's profiles and real report states", async locale => {
    const m = getDictionary(locale).mirrors;
    vi.mocked(authenticatedGet).mockResolvedValueOnce(Response.json([{ ...mockMirrors[0], organizationID }]));
    post.mockResolvedValueOnce({ response: new Response(null, { status: 200 }), data: mockMirrorReport });
    await renderPage(locale);

    expect(screen.getByRole("heading", { level: 1, name: m.title })).toBeInTheDocument();
    expect(screen.getByRole("region", { name: m.profilesHeading })).toBeInTheDocument();
    expect(screen.getByText(mockMirrors[0].name)).toBeInTheDocument();
    expect(authenticatedGet).toHaveBeenCalledWith(`/api/orgs/${organizationID}/mirrors`);
    expect(screen.queryByText(m.report.fail)).not.toBeInTheDocument();

    fireEvent.change(screen.getByLabelText(m.live.dependencies), { target: { value: "https://github.com/example/kit\ninvalid" } });
    fireEvent.click(screen.getByRole("button", { name: m.live.run }));
    expect(await screen.findByText(m.report.fail)).toBeInTheDocument();
    expect(screen.getByRole("region", { name: m.report.heading })).toBeInTheDocument();
    expect(screen.getByText(m.report.status.registry_miss)).toBeInTheDocument();
    expect(screen.getByText(m.report.invalidHeading)).toBeInTheDocument();
    expect(post).toHaveBeenCalledWith("/api/orgs/{id}/mirror-report", expect.objectContaining({
      params: { path: { id: organizationID } },
      body: { dependencies: ["https://github.com/example/kit", "invalid"] },
    }));
  });

  it("does not display a profile from a different organization or manufacture a passing report on denied requests", async () => {
    const m = getDictionary("en").mirrors;
    vi.mocked(authenticatedGet).mockResolvedValueOnce(Response.json([{ ...mockMirrors[0], organizationID: "other" }]));
    post.mockResolvedValueOnce({ response: new Response(null, { status: 403 }) });
    await renderPage("en");
    expect(screen.queryByText(mockMirrors[0].name)).not.toBeInTheDocument();

    fireEvent.change(screen.getByLabelText(m.live.dependencies), { target: { value: "invalid" } });
    fireEvent.click(screen.getByRole("button", { name: m.live.run }));
    expect(await screen.findByText(m.live.denied)).toBeInTheDocument();
    expect(screen.queryByText(m.report.pass)).not.toBeInTheDocument();
  });

  it("separates an empty profile list from a passing diagnostic", async () => {
    const m = getDictionary("en").mirrors;
    vi.mocked(authenticatedGet).mockResolvedValueOnce(Response.json([]));
    post.mockResolvedValueOnce({ response: new Response(null, { status: 200 }),
      data: { pass: true, violationCount: 0, invalidURLs: [], dependencies: [] } });
    await renderPage("en");
    expect(screen.getByText(m.live.empty)).toBeInTheDocument();
    fireEvent.change(screen.getByLabelText(m.live.dependencies), { target: { value: "https://mirror.example/kit" } });
    fireEvent.click(screen.getByRole("button", { name: m.live.run }));
    expect(await screen.findByText(m.report.pass)).toBeInTheDocument();
  });

  it("discards an in-flight report when the selected organization changes", async () => {
    const m = getDictionary("en").mirrors;
    post.mockImplementationOnce(() => new Promise(() => {}));
    const { rerender } = render(<MirrorReportPanel key={organizationID} locale="en" organizationID={organizationID} />);
    fireEvent.change(screen.getByLabelText(m.live.dependencies), { target: { value: "https://mirror.example/kit" } });
    fireEvent.click(screen.getByRole("button", { name: m.live.run }));
    const signal = post.mock.calls[0][1].signal as AbortSignal;
    rerender(<MirrorReportPanel key="next-org" locale="en" organizationID="next-org" />);
    expect(signal.aborted).toBe(true);
    expect(screen.getByLabelText(m.live.dependencies)).toHaveValue("");
  });
});
