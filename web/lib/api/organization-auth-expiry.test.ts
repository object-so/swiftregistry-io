import { afterEach, describe, expect, it, vi } from "vitest";

const session = vi.hoisted(() => ({ present: true }));
vi.mock("next/headers", () => ({ cookies: async () => ({ get: () => session.present ? { value: "fixture-session" } : undefined }), headers: async () => new Headers() }));
vi.mock("next/navigation", () => ({ redirect: (url: string) => { throw new Error(`REDIRECT:${url}`); } }));
import { getSessionUser } from "@/lib/auth/session";
import { getMyOrgs, getPackagesForOrgs, getScopesForOrgs, getMembersForOrg, getTeamsForOrg } from "./orgs";
import { getTokensForOrg } from "./tokens";
import { getAuditEventsForOrg } from "./audit";

const organization = { id: "11111111-1111-4111-8111-111111111111", name: "Fixture", slug: "fixture", role: "owner" as const };
const getters = [
  ["organizations", (locale: string) => getMyOrgs(locale)],
  ["packages", (locale: string) => getPackagesForOrgs([organization], locale)],
  ["scopes", (locale: string) => getScopesForOrgs([organization], locale)],
  ["members", (locale: string) => getMembersForOrg(organization.id, locale)],
  ["teams", (locale: string) => getTeamsForOrg(organization.id, locale)],
  ["tokens", (locale: string) => getTokensForOrg(organization.id, locale)],
  ["audit", (locale: string) => getAuditEventsForOrg(organization.id, locale, 2)],
] as const;

afterEach(() => { session.present = true; vi.unstubAllEnvs(); vi.unstubAllGlobals(); });
for (const locale of ["ko", "en", "ja"]) {
  describe.each(getters)(`SSR ${locale} %s after authenticated Me`, (_name, get) => {
    async function setup(status: number) {
      vi.stubEnv("API_INTERNAL_URL", "http://fixture.invalid");
      vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN", "");
      vi.stubEnv("NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL", "");
      const fetch = vi.fn(async (url: string) => url.endsWith("/api/auth/me")
        ? new Response(JSON.stringify({ user: { id: "fixture-user" }, memberships: [] }))
        : new Response(JSON.stringify(status === 200 ? [] : { error: "fixture" }), { status }));
      vi.stubGlobal("fetch", fetch);
      expect(await getSessionUser()).toMatchObject({ user: { id: "fixture-user" } });
      return fetch;
    }
    it("redirects to the current language when access expires after Me succeeded", async () => {
      const fetch = await setup(401);
      await expect(get(locale)).rejects.toThrow(`REDIRECT:/${locale}/login`);
      expect(fetch).toHaveBeenCalledTimes(2);
    });
    it("redirects rather than fabricating an empty collection when the cookie disappears", async () => {
      const fetch = await setup(200);
      session.present = false;
      await expect(get(locale)).rejects.toThrow(`REDIRECT:/${locale}/login`);
      expect(fetch).toHaveBeenCalledTimes(1);
    });
    it("keeps an authenticated empty collection empty", async () => {
      await setup(200);
      expect(await get(locale)).toEqual([]);
    });
    it("preserves backend failure instead of presenting an empty collection", async () => {
      await setup(500);
      await expect(get(locale)).rejects.toThrow("500");
    });
  });
}
