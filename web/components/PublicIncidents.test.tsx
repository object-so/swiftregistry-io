import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, expect, it, vi } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { getPublicIncident, getPublicIncidents, type PublicIncident, type IncidentReadResult } from "@/lib/api/public-incidents";
import { PublicIncidentDetail, PublicIncidentHistory } from "./PublicIncidents";
vi.mock("@/lib/api/public-incidents", () => ({ getPublicIncident: vi.fn(), getPublicIncidents: vi.fn() }));
vi.mock("next/navigation", () => ({ usePathname: () => "/en/status/incidents/unknown" }));
it.each([{ kind: "unavailable" } as const, { kind: "rateLimited", retryAfter: 60 } as const])("retains a document failure until explicit retry: $kind", async initialFailure => {
  vi.mocked(getPublicIncident).mockResolvedValue({ kind: "found", value: record });
  render(<PublicIncidentDetail id="fixture-1" locale="en" initialFailure={initialFailure} />);
  expect(await screen.findByRole("alert")).toHaveTextContent(initialFailure.kind === "rateLimited" ? getDictionary("en").status.incident.rateLimited : getDictionary("en").appError.body);
  expect(getPublicIncident).not.toHaveBeenCalled();
  fireEvent.click(screen.getByRole("button", { name: getDictionary("en").appError.retry }));
  await screen.findByRole("heading", { name: text.en });expect(getPublicIncident).toHaveBeenCalledTimes(1);
});
afterEach(() => { cleanup(); vi.resetAllMocks(); });
const text = { ko: "합성 기록", en: "Synthetic record", ja: "合成記録" };
const record: PublicIncident = { id: "fixture-1", title: text, severity: "degraded", affected: ["cdn"], startedAt: "2026-10-16T01:00:00Z",
  updates: [{ at: "2026-10-16T01:00:00Z", status: "investigating", text }, { at: "2026-10-16T02:00:00Z", status: "monitoring", text }] };
it.each(locales)("%s distinguishes loading, empty history and request failure", async locale => {
  let resolve!: (r: IncidentReadResult<PublicIncident[]>) => void;
  vi.mocked(getPublicIncidents).mockImplementationOnce(() => new Promise(r => { resolve = r; }));
  render(<PublicIncidentHistory locale={locale} />); expect(screen.getByRole("status")).toHaveTextContent(getDictionary(locale).signingUI.loading);
  await act(async () => resolve({ kind: "found", value: [] }));
  expect(screen.getByText(getDictionary(locale).status.noIncidents)).toBeInTheDocument();expect(screen.queryByRole("alert")).not.toBeInTheDocument();
});
it("shows a failure instead of empty success and retries only on user action", async () => {
  vi.mocked(getPublicIncidents).mockResolvedValueOnce({ kind: "unavailable" }).mockResolvedValueOnce({ kind: "found", value: [] });
  render(<PublicIncidentHistory locale="en" />);await screen.findByRole("alert");
  expect(screen.queryByText(getDictionary("en").status.noIncidents)).not.toBeInTheDocument();expect(getPublicIncidents).toHaveBeenCalledTimes(1);
  fireEvent.click(screen.getByRole("button", { name: getDictionary("en").appError.retry }));
  await screen.findByText(getDictionary("en").status.noIncidents);expect(getPublicIncidents).toHaveBeenCalledTimes(2);
});
it("links only actual records with the locale and a single encoded ID segment", async () => {
  vi.mocked(getPublicIncidents).mockResolvedValue({ kind: "found", value: [record] });
  render(<PublicIncidentHistory locale="ja" />);const link=await screen.findByRole("link", { name: text.ja });
  expect(link).toHaveAttribute("href", "/ja/status/incidents/fixture-1");expect(screen.getByText(getDictionary("ja").status.incident.severities.degraded)).toBeInTheDocument();
});
it.each(locales)("%s renders real detail, latest-first timeline and optional fields without HTML execution", async locale => {
  const value={...record,title:{...text,[locale]:"<script>literal</script>"},rootCause:text};
  vi.mocked(getPublicIncident).mockResolvedValue({kind:"found",value});render(<PublicIncidentDetail id="fixture-1" locale={locale}/>);
  expect(await screen.findByRole("heading",{level:1,name:"<script>literal</script>"})).toHaveTextContent("<script>literal</script>");
  expect(document.querySelector("script")).toBeNull();expect(screen.getByText(getDictionary(locale).status.incident.rootCause)).toBeInTheDocument();
  expect(screen.queryByText(getDictionary(locale).status.incident.prevention)).not.toBeInTheDocument();
  const times=[...document.querySelectorAll("ol time")].map(x=>x.getAttribute("datetime"));
  expect(times).toEqual([record.updates[1].at,record.updates[0].at]);
});
it("renders a not-found view and distinguishes rate limiting", async () => {
  vi.mocked(getPublicIncident).mockResolvedValueOnce({kind:"notFound"});
  const view=render(<PublicIncidentDetail id="unknown" locale="en"/>);await screen.findByText(getDictionary("en").error.title);view.unmount();
  vi.mocked(getPublicIncident).mockResolvedValueOnce({kind:"rateLimited",retryAfter:60});
  render(<PublicIncidentDetail id="fixture-1" locale="en"/>);expect(await screen.findByRole("alert")).toHaveTextContent(getDictionary("en").status.incident.rateLimited);
});
it("aborts obsolete navigation and ignores a late result even when the transport ignores cancellation", async () => {
  let resolve!: (r: IncidentReadResult<PublicIncident>)=>void;
  vi.mocked(getPublicIncident).mockImplementationOnce(()=>new Promise(r=>{resolve=r;})).mockResolvedValueOnce({kind:"found",value:{...record,id:"next",title:{...text,en:"Next record"}}});
  const view=render(<PublicIncidentDetail id="fixture-1" locale="en"/>);expect(getPublicIncident).toHaveBeenCalledTimes(1);const signal=vi.mocked(getPublicIncident).mock.calls[0][2]!;
  view.rerender(<PublicIncidentDetail id="next" locale="en"/>);expect(signal.aborted).toBe(true);await screen.findByRole("heading",{name:"Next record"});
  await act(async()=>resolve({kind:"found",value:record}));expect(screen.queryByRole("heading",{name:text.en})).not.toBeInTheDocument();
});
