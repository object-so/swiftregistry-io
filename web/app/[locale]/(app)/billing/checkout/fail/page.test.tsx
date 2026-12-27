import { render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("@/lib/auth/session", () => ({ getSessionUser: vi.fn() }));
vi.mock("next/navigation", () => ({ redirect: (path: string) => { throw new Error(`redirect:${path}`); } }));

import { getSessionUser } from "@/lib/auth/session";
import { getDictionary } from "@/lib/i18n";
import FailPage from "./page";

const providerQuery = { code: "PROVIDER_DECLINED_FIXTURE", message: "Private provider diagnostic fixture" };
const props = { params: Promise.resolve({ locale: "ko" }), searchParams: Promise.resolve(providerQuery) };
const copy = getDictionary("ko").billing;

describe("billing failure return", () => {
  beforeEach(() => { vi.clearAllMocks(); });

  it("redirects missing sessions to the localized login page", async () => {
    vi.mocked(getSessionUser).mockResolvedValue(null);
    await expect(FailPage(props)).rejects.toThrow(/^redirect:\/ko\/login$/);
  });

  it("shows a generic failure and a clean billing link to a signed-in user", async () => {
    vi.mocked(getSessionUser).mockResolvedValue({
      user: { id: "dummy-user", email: "dummy@example.invalid", name: "Dummy" },
      memberships: [],
    });

    const { container } = render(await FailPage(props));

    expect(screen.getByRole("heading", { level: 1 })).toHaveTextContent(copy.title);
    expect(screen.getByRole("alert")).toHaveTextContent(copy.failed);
    expect(screen.getByRole("link", { name: copy.title })).toHaveAttribute("href", "/ko/billing");
    for (const value of Object.values(providerQuery)) expect(container).not.toHaveTextContent(value);
  });
});
