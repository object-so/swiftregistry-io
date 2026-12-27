import { cleanup, render } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { headers } from "next/headers";
import { notFound } from "next/navigation";
import { checkReleaseDocument, type ReleaseDocumentResult } from "@/lib/api/release-document";
import { PublicReleaseDetail } from "@/components/PublicReleaseDetail";
import { getDictionary } from "@/lib/i18n";
import ReleasePage, { dynamic, runtime, generateMetadata } from "./page";

vi.mock("next/headers", () => ({ headers: vi.fn(async () => new Headers({ "X-Forwarded-For": "203.0.113.1" })) }));
vi.mock("next/navigation", () => ({ notFound: vi.fn(() => { throw new Error("NEXT_NOT_FOUND"); }) }));
vi.mock("@/lib/api/release-document", () => ({ checkReleaseDocument: vi.fn() }));
vi.mock("@/components/PublicReleaseDetail", () => ({ PublicReleaseDetail: vi.fn(() => <p>release panel</p>) }));
const params = () => Promise.resolve({ locale: "en", scope: "ACME", name: "Widgets", version: "1.2.0+ios" });
beforeEach(() => {
  vi.mocked(checkReleaseDocument).mockReset().mockResolvedValue({ kind: "present" });
  vi.mocked(notFound).mockClear(); vi.mocked(PublicReleaseDetail).mockClear();
  vi.mocked(headers).mockResolvedValue(new Headers({ "X-Forwarded-For": "203.0.113.1" }));
});
afterEach(cleanup);
it("is a dynamic Node document and never probes from metadata generation", async () => {
  expect(dynamic).toBe("force-dynamic"); expect(runtime).toBe("nodejs");
  const metadata = await generateMetadata({ params: params() });
  expect(metadata.title).toBe("ACME.Widgets 1.2.0+ios — Swift Registry");
  expect(metadata.description).toBe(getDictionary("en").package.releases);
  expect(metadata.alternates?.canonical).toBe("https://swiftregistry.io/en/packages/ACME/Widgets/1.2.0%2Bios");
  expect(metadata.alternates?.languages).toMatchObject({ ja: "https://swiftregistry.io/ja/packages/ACME/Widgets/1.2.0%2Bios" });
  expect(checkReleaseDocument).not.toHaveBeenCalled();
});
it("uses registered metadata before declaring a missing document", async () => {
  vi.mocked(checkReleaseDocument).mockResolvedValue({ kind: "notFound" });
  await expect(ReleasePage({ params: params() })).rejects.toThrow("NEXT_NOT_FOUND");
  expect(checkReleaseDocument).toHaveBeenCalledWith("ACME", "Widgets", "1.2.0+ios", "en", "203.0.113.1");
  expect(PublicReleaseDetail).not.toHaveBeenCalled();
});
it.each([{ kind: "present" }, { kind: "gone" }, { kind: "unavailable" }, { kind: "rateLimited", retryAfter: 60 }] satisfies ReleaseDocumentResult[])(
  "preserves the initial result %j without turning failures into missing", async outcome => {
    vi.mocked(checkReleaseDocument).mockResolvedValue(outcome);
    render(await ReleasePage({ params: params() }));
    expect(checkReleaseDocument).toHaveBeenCalledTimes(1);
    expect(notFound).not.toHaveBeenCalled();
    expect(PublicReleaseDetail).toHaveBeenCalledWith(expect.objectContaining({ locale: "en", scope: "ACME", name: "Widgets", version: "1.2.0+ios", initialOutcome: outcome }), undefined);
  });
it("does not fabricate a client source when the ingress header is absent", async () => {
  vi.mocked(headers).mockResolvedValue(new Headers());
  vi.mocked(checkReleaseDocument).mockResolvedValue({ kind: "unavailable" });
  await ReleasePage({ params: params() });
  expect(checkReleaseDocument).toHaveBeenCalledWith("ACME", "Widgets", "1.2.0+ios", "en", null);
});
