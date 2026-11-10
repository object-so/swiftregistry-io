import { render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import TeamPage from "./page";

vi.mock("next/navigation", () => ({ redirect: vi.fn() }));

// next/headers의 cookies()는 요청 스코프 밖(vitest)에서 던지므로 세션 조회를 모킹한다(audit.test와 동일).
vi.mock("@/lib/auth/session", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/auth/session")>();
  return {
    ...actual,
    authenticatedGet: vi.fn().mockImplementation(async () => new Response("[]", { status: 200 })),
    getSessionUser: vi.fn().mockResolvedValue({
      user: { id: "u1", email: "dev@example.com", name: "Dev" },
      memberships: [],
    }),
  };
});

const getMembersForOrg = vi.fn();
vi.mock("@/lib/api/orgs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/lib/api/orgs")>();
  return {
    ...actual,
    getMyOrgs: vi.fn().mockResolvedValue([
      { id: "00000000-0000-0000-0000-0000000000b1", name: "Zeta", slug: "zeta", role: "owner" },
      { id: "00000000-0000-0000-0000-0000000000a1", name: "Acme", slug: "acme", role: "owner" },
      { id: "00000000-0000-0000-0000-0000000000c1", name: "Aaa", slug: "aaa", role: "member" },
    ]),
    getMembersForOrg: (id: string) => getMembersForOrg(id),
  };
});

describe("TeamPage", () => {
  it.each(locales)("%s 로케일에서 owner 조직의 멤버와 역할을 렌더한다", async (locale) => {
    const t = getDictionary(locale).team;
    getMembersForOrg.mockResolvedValue([
      { userID: "u1", email: "dev@example.com", name: "Dev", role: "owner", createdAt: null },
      { userID: "u2", email: "m@example.com", name: "Mia", role: "member", createdAt: null },
    ]);
    render(await TeamPage({ params: Promise.resolve({ locale }), searchParams: Promise.resolve({ org: "00000000-0000-0000-0000-0000000000a1" }) }));

    expect(screen.getByRole("heading", { level: 1, name: t.title })).toBeInTheDocument();
    // URL에서 선택한 조직의 멤버와 역할을 표시한다.
    expect(getMembersForOrg).toHaveBeenLastCalledWith("00000000-0000-0000-0000-0000000000a1");
    expect(screen.getByText("Acme")).toBeInTheDocument();
    expect(screen.getByText("m@example.com")).toBeInTheDocument();
    expect(screen.getByText(t.roles.owner)).toBeInTheDocument();
    expect(screen.getAllByText(t.roles.member)[0]).toBeInTheDocument();
  });
});
