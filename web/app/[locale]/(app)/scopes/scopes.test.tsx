import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import ScopesPage from "./page";

vi.mock("next/navigation", () => ({ redirect: vi.fn() }));

// page.tsx가 클라이언트 네비게이션 재인증 가드로 getSessionUser()를 직접 호출한다(#230 패턴) —
// next/headers의 cookies()는 실제 요청 스코프 밖(vitest)에서 호출되면 던지므로 모킹한다.
vi.mock("@/lib/auth/session", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/auth/session")>();
  return {
    ...actual,
    getSessionUser: vi.fn().mockResolvedValue({
      user: { id: "u1", email: "dev@example.com", name: "Dev" },
      memberships: [],
    }),
  };
});

vi.mock("@/lib/api/orgs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/api/orgs")>();
  return {
    ...actual,
    getMyOrgs: vi.fn().mockResolvedValue([
      { id: "00000000-0000-0000-0000-0000000000a1", name: "Acme", slug: "acme", role: "owner" },
    ]),
    getScopesForOrgs: vi.fn().mockResolvedValue([
      {
        name: "acme",
        createdAt: "2026-01-01T00:00:00Z",
        organizationID: "00000000-0000-0000-0000-0000000000a1",
        organizationName: "Acme",
      },
    ]),
    getPackagesForOrgs: vi.fn().mockResolvedValue([
      { scope: "acme", name: "widgets", visibility: "public" },
    ]),
  };
});

async function renderPage(locale: string) {
  render(await ScopesPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: "00000000-0000-0000-0000-0000000000a1" }) }));
}

describe("ScopesPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale).scopes;
    await renderPage(locale);

    expect(
      screen.getByRole("heading", { level: 1, name: t.title }),
    ).toBeInTheDocument();
    expect(screen.getByText("acme")).toBeInTheDocument();
    expect(screen.getByText("Acme")).toBeInTheDocument();
    // acme scope엔 위 mock 기준 패키지 1개(widgets)가 속한다.
    expect(screen.getByText("1")).toBeInTheDocument();
  });
});
