import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { PublicPackageReleases } from "./PublicPackageReleases";
import { getPublicReleaseList, type PublicReleaseListResult } from "@/lib/api/public-release";
vi.mock("@/lib/api/public-release", () => ({ getPublicReleaseList: vi.fn() }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/packages/acme/widgets" }));
const found: PublicReleaseListResult = { kind: "found", id: "acme.widgets", releases: [{ version: "1.2.0", withdrawn: false }, { version: "1.1.0", withdrawn: true }] };
beforeEach(() => vi.mocked(getPublicReleaseList).mockReset().mockResolvedValue(found));
afterEach(cleanup);
it("links actual canonical versions and retains withdrawal without sample claims", async () => {
  render(<PublicPackageReleases locale="en" scope="ACME" name="Widgets" />);
  expect(await screen.findByRole("link", { name: "1.2.0" })).toHaveAttribute("href", "/en/packages/acme/widgets/1.2.0");
  expect(screen.getByRole("link", { name: "1.1.0" })).toHaveAttribute("href", "/en/packages/acme/widgets/1.1.0");
  expect(screen.getByText("Withdrawn")).toBeVisible();
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("acme.widgets");
  expect(screen.queryByText(/\.package\(id:/)).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("combobox"));
  expect(screen.queryByRole("option", { name: "1.1.0" })).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("option", { name: "1.2.0" }));
  expect(screen.getByText('.package(id: "acme.widgets", from: "1.2.0")')).toBeVisible();
  expect(screen.queryByText(/Latest|Verified|downloads|Alamofire/)).not.toBeInTheDocument();
});
it("retains canonical identity for an empty real list", async () => {
  vi.mocked(getPublicReleaseList).mockResolvedValue({ ...found, releases: [] });
  render(<PublicPackageReleases locale="en" scope="ACME" name="Widgets" />);
  expect(await screen.findByText("Not provided")).toBeVisible();
  expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent("acme.widgets");
});
it("distinguishes recognized absence from unavailable and only manually retries", async () => {
  vi.mocked(getPublicReleaseList).mockResolvedValueOnce({ kind: "unavailable" }).mockResolvedValueOnce({ kind: "notFound" });
  render(<PublicPackageReleases locale="en" scope="acme" name="widgets" />);
  await screen.findByRole("alert");expect(getPublicReleaseList).toHaveBeenCalledTimes(1);
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  expect(await screen.findByRole("heading", { name: "Page not found" })).toBeVisible();
});
it("aborts obsolete package navigation and rejects delayed old results", async () => {
  let resolveOld: (value: PublicReleaseListResult) => void = () => {};let signal: AbortSignal | undefined;
  vi.mocked(getPublicReleaseList).mockImplementationOnce((_s, _n, _l, s) => { signal = s;return new Promise(resolve => { resolveOld = resolve; }); });
  const view = render(<PublicPackageReleases locale="en" scope="acme" name="old" />);
  await waitFor(() => expect(getPublicReleaseList).toHaveBeenCalledTimes(1));
  view.rerender(<PublicPackageReleases locale="en" scope="acme" name="widgets" />);
  await screen.findByRole("link", { name: "1.2.0" });expect(signal?.aborted).toBe(true);
  await act(async () => { resolveOld({ kind: "notFound" }); });
  expect(screen.getByRole("link", { name: "1.2.0" })).toBeVisible();
});

it.each(["unavailable", "rateLimited"] as const)("does not automatically repeat a seeded %s list read", async kind => {
  const initialOutcome = kind === "rateLimited" ? { kind, retryAfter: 60 } : { kind };
  render(<PublicPackageReleases locale="en" scope="acme" name="widgets" initialOutcome={initialOutcome} />);
  expect(screen.getByRole("alert")).toBeVisible();expect(getPublicReleaseList).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: "Try again" }));
  await screen.findByRole("link", { name: "1.2.0" });expect(getPublicReleaseList).toHaveBeenCalledTimes(1);
});

it("reuses an initial canonical list without any duplicate browser request", async () => {
  render(<PublicPackageReleases locale="en" scope="ACME" name="Widgets" initialOutcome={{ kind: "present", list: found }} />);
  await screen.findByRole("link", { name: "1.2.0" });
  expect(getPublicReleaseList).not.toHaveBeenCalled();
});
