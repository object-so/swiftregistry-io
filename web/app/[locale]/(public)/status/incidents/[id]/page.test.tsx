import { afterEach, expect, it, vi } from "vitest";
import type { PublicIncident } from "@/lib/api/public-incidents";
import Page from "./page";
import { checkIncidentDocument } from "@/lib/api/incident-document";
import { notFound } from "next/navigation";
vi.mock("@/lib/api/incident-document", () => ({ checkIncidentDocument: vi.fn() }));
vi.mock("next/headers", () => ({ headers: async () => new Headers({ "x-forwarded-for": "203.0.113.1", cookie: "synthetic-only", authorization: "synthetic-only" }) }));
vi.mock("next/navigation", () => ({ notFound: vi.fn(() => { throw new Error("INCIDENT_NOT_FOUND"); }), usePathname: () => "/en/status/incidents/fixture-1" }));
afterEach(() => vi.resetAllMocks());
const params = Promise.resolve({ locale: "en", id: "fixture-1" });
it("terminates a missing document on the server before returning its shell", async () => {
  vi.mocked(checkIncidentDocument).mockResolvedValue({ kind: "notFound" });
  await expect(Page({ params })).rejects.toThrow("INCIDENT_NOT_FOUND");expect(notFound).toHaveBeenCalledTimes(1);
  expect(checkIncidentDocument).toHaveBeenCalledWith("fixture-1", "en", "203.0.113.1");
});
it("passes the validated incident to the initial document", async () => {
  const incident = { id: "fixture-1" } as PublicIncident;
  vi.mocked(checkIncidentDocument).mockResolvedValue({ kind: "present", incident });
  const page = await Page({ params });expect(page.props).toMatchObject({ locale: "en", id: "fixture-1", initialIncident: incident });expect(page.props.initialFailure).toBeUndefined();expect(notFound).not.toHaveBeenCalled();
});
it.each([{ kind: "unavailable" } as const, { kind: "rateLimited", retryAfter: 60 } as const])("passes $kind through without a missing decision or automatic retry", async failure => {
  vi.mocked(checkIncidentDocument).mockResolvedValue(failure);
  const page = await Page({ params });expect(page.props.initialFailure).toEqual(failure);expect(notFound).not.toHaveBeenCalled();expect(checkIncidentDocument).toHaveBeenCalledTimes(1);
});
