import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import AuditPage from "./page";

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
  };
});

vi.mock("@/lib/api/audit", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/api/audit")>();
  return {
    ...actual,
    getAuditEventsForOrg: vi.fn().mockResolvedValue([
      {
        id: "e1",
        action: "token.issued",
        subject: "ci-publish",
        outcome: "success",
        actorLabel: "dev@example.com",
        detail: "scopes=package:read",
        createdAt: "2026-01-01T00:00:00Z",
      },
    ]),
  };
});

async function renderPage(locale: string) {
  render(
    await AuditPage({
      params: Promise.resolve({ locale }),
      searchParams: Promise.resolve({ org: "00000000-0000-0000-0000-0000000000a1" }),
    }),
  );
}

describe("AuditPage", () => {
  it.each(locales)("%s 로케일 핵심 콘텐츠를 렌더한다", async (locale) => {
    const t = getDictionary(locale).audit;
    await renderPage(locale);

    expect(
      screen.getByRole("heading", { level: 1, name: t.title }),
    ).toBeInTheDocument();
    expect(screen.getByText("Acme")).toBeInTheDocument();
    expect(screen.getByText("dev@example.com")).toBeInTheDocument();
    expect(screen.getByText(t.action["token.issued"])).toBeInTheDocument();
    expect(screen.getByText("ci-publish")).toBeInTheDocument();
  });
});
