import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import PackagesPage from "./page";

vi.mock("next/headers", () => ({ headers: async () => new Headers({ "x-forwarded-for": "127.0.0.1" }) }));

beforeEach(() => vi.stubEnv("API_INTERNAL_URL", "https://registry.example.test"));
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
});

describe.each(locales)("public search responses in %s", locale => {
  const t = getDictionary(locale).packages;
  const search = () => PackagesPage({
    params: Promise.resolve({ locale }), searchParams: Promise.resolve({ q: "fixture" }),
  });

  it.each([
    [401, "denied"], [403, "denied"], [404, "notFound"],
    [429, "rateLimited"], [503, "unavailable"], [200, "unavailable"],
  ] as const)("shows an error for HTTP %i or an invalid success payload", async (status, kind) => {
    const type = status === 404 ? "tag:swiftregistry.io,2026-10-16:registry-resource-not-found" : "about:blank";
    vi.stubGlobal("fetch", vi.fn(async () => Response.json(
      status === 200 ? { results: "invalid" } : { type, status, title: "Fixture error" },
      { status, headers: {
        "Content-Version": "1", "Retry-After": "60",
        "Content-Type": status === 200 ? "application/json" : "application/problem+json",
      } },
    )));
    render(await search());
    expect(screen.getByRole("alert")).toHaveTextContent(t.searchErrors[kind]);
    expect(screen.queryByText(t.empty)).not.toBeInTheDocument();
    expect(screen.queryByRole("heading", { level: 2 })).not.toBeInTheDocument();
  });

  it("shows an empty result only after a successful empty response", async () => {
    vi.stubGlobal("fetch", vi.fn(async () => Response.json(
      { results: [], total: 0, offset: 0, limit: 6 }, { headers: { "Content-Version": "1" } },
    )));
    render(await search());
    expect(screen.getByText(t.empty)).toBeInTheDocument();
    expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  });

  it("renders the unavailable message after the search deadline", async () => {
    vi.useFakeTimers();
    vi.stubGlobal("fetch", vi.fn((_url: URL, init: RequestInit) =>
      new Promise<Response>((_resolve, reject) => init.signal?.addEventListener(
        "abort", () => reject(new Error("fixture request aborted")), { once: true },
      )),
    ));
    const page = search();
    await vi.advanceTimersByTimeAsync(10_000);
    render(await page);
    expect(screen.getByRole("alert")).toHaveTextContent(t.searchErrors.unavailable);
    expect(screen.queryByText(t.empty)).not.toBeInTheDocument();
  });
});
