import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { PublicReleaseDetail } from "./PublicReleaseDetail";
import { getPublicRelease, type PublicReleaseResult } from "@/lib/api/public-release";

vi.mock("@/lib/api/public-release", () => ({ getPublicRelease: vi.fn() }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/packages/acme/widgets/1.2.0" }));
const manifest = "// <script>synthetic text only</script>\nimport PackageDescription";
const found: PublicReleaseResult = { kind: "found", release: { id: "acme.widgets", version: "1.2.0", publishedAt: "2026-10-16T00:00:00Z",
  checksum: "a".repeat(64), archiveURL: "https://registry.example.test/acme/widgets/1.2.0.zip", manifest } };
beforeEach(() => vi.mocked(getPublicRelease).mockReset().mockResolvedValue(found));
afterEach(cleanup);

it.each([["ko", "사용 가능"], ["en", "Available"], ["ja", "利用可能"]] as const)("renders canonical release fields in %s", async (locale, available) => {
  render(<PublicReleaseDetail locale={locale} scope="ACME" name="Widgets" version="1.2.0+ios" />);
  expect(await screen.findByText(available)).toBeInTheDocument();
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("acme.widgets");
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("1.2.0");
  expect(screen.getByRole("region", { name: /Package\.swift/ }).querySelector("code")?.textContent).toBe(manifest);
  expect(screen.getByText("a".repeat(64))).toBeInTheDocument();
  expect(screen.getByText("https://registry.example.test/acme/widgets/1.2.0.zip")).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "← acme.widgets" })).toHaveAttribute("href", `/${locale}/packages/acme/widgets`);
  expect(document.querySelector("script")).toBeNull();
  expect(screen.queryByText(/Signed|verified|MIT|진재명/)).not.toBeInTheDocument();
});
it("does not fabricate optional metadata, manifests or archives", async () => {
  vi.mocked(getPublicRelease).mockResolvedValue({ kind: "found", release: { ...found.release, publishedAt: null, checksum: null, archiveURL: null, manifest: null } });
  render(<PublicReleaseDetail locale="en" scope="acme" name="widgets" version="1.2.0" />);
  await screen.findByText("Available");
  expect(screen.getAllByText("Not provided")).toHaveLength(3);
  expect(screen.queryByRole("button")).not.toBeInTheDocument();
  expect(document.querySelector("time")).toBeNull();
});
it("keeps a seeded withdrawn release distinct without available or download controls", () => {
  render(<PublicReleaseDetail locale="en" scope="ACME" name="Widgets" version="1.1.0+ios" initialOutcome={{ kind: "gone" }} />);
  expect(screen.getByText("Withdrawn")).toBeInTheDocument();
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("1.1.0+ios");
  expect(screen.queryByText("Available")).not.toBeInTheDocument();
  expect(screen.queryByText(/Artifact download URL/)).not.toBeInTheDocument();
  expect(screen.getByRole("link", { name: "Releases" })).toHaveAttribute("href", "/en/packages/ACME/Widgets#releases");
  expect(getPublicRelease).not.toHaveBeenCalled();
});
it.each(["unavailable", "rateLimited"] as const)("holds seeded %s until manual retry", async kind => {
  const initialOutcome = kind === "rateLimited" ? { kind, retryAfter: 60 } : { kind };
  render(<PublicReleaseDetail locale="en" scope="acme" name="widgets" version="1.2.0" initialOutcome={initialOutcome} />);
  expect(screen.getByRole("alert")).toBeInTheDocument();
  expect(getPublicRelease).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  await screen.findByText("Available"); expect(getPublicRelease).toHaveBeenCalledTimes(1);
});
it("reuses the localized missing page for recognized client absence", async () => {
  vi.mocked(getPublicRelease).mockResolvedValue({ kind: "notFound" });
  render(<PublicReleaseDetail locale="en" scope="acme" name="missing" version="1.2.0" />);
  expect(await screen.findByRole("heading", { name: "Page not found" })).toBeInTheDocument();
});
it("aborts an obsolete request and ignores its delayed result", async () => {
  let resolveOld: (result: PublicReleaseResult) => void = () => {};
  let oldSignal: AbortSignal | undefined;
  vi.mocked(getPublicRelease).mockImplementationOnce((_scope, _name, _version, _locale, signal) => {
    oldSignal = signal; return new Promise(resolve => { resolveOld = resolve; });
  }).mockResolvedValue({ kind: "found", release: { ...found.release, version: "2.0.0", checksum: "b".repeat(64) } });
  const view = render(<PublicReleaseDetail locale="en" scope="acme" name="widgets" version="1.2.0" />);
  await waitFor(() => expect(getPublicRelease).toHaveBeenCalledTimes(1));
  view.rerender(<PublicReleaseDetail locale="en" scope="acme" name="widgets" version="2.0.0" />);
  await screen.findByText("b".repeat(64));
  expect(oldSignal?.aborted).toBe(true);
  await act(async () => { resolveOld(found); });
  expect(screen.queryByText("a".repeat(64))).not.toBeInTheDocument();
});

it("uses initial validated metadata once and refreshes it on explicit retry", async () => {
  const metadata = { id: "acme.widgets", version: "1.2.0", metadata: {}, resources: [] };
  vi.mocked(getPublicRelease).mockResolvedValueOnce({ kind: "unavailable" }).mockResolvedValueOnce(found);
  render(<PublicReleaseDetail locale="en" scope="acme" name="widgets" version="1.2.0" initialOutcome={{ kind: "present", metadata }} />);
  await screen.findByRole("alert");
  expect(getPublicRelease).toHaveBeenNthCalledWith(1,"acme","widgets","1.2.0","en",expect.any(AbortSignal),metadata);
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));await screen.findByText("Available");
  expect(getPublicRelease).toHaveBeenLastCalledWith("acme","widgets","1.2.0","en",expect.any(AbortSignal),undefined);
});
