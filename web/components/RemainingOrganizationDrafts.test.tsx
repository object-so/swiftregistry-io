import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeAll, beforeEach, afterAll, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { OrganizationDraftContext } from "./OrganizationDraft";
import { IntegrationSnippetManager } from "./IntegrationSnippetManager";
import { CertificateDetail } from "./CertificateDetail";
import { NewOrgForm } from "./NewOrgForm";

const api = vi.hoisted(() => ({ post: vi.fn(), request: vi.fn(), push: vi.fn(), refresh: vi.fn() }));
vi.mock("@/lib/api/client", async original => ({ ...await original<typeof import("@/lib/api/client")>(), createManagementClient: () => ({ POST: api.post }) }));
vi.mock("@/lib/api/dashboard-signing", () => ({ dashboardRequest: api.request }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: api.push, refresh: api.refresh }) }));
const t = getDictionary("en"), org = { id: "org1", slug: "alpha", name: "Alpha", role: "owner" as const };
const labels = { ...t.dash.create, copy: t.codeBlock.copy, copied: t.codeBlock.copied, failed: t.codeBlock.failed, region: t.codeBlock.region, backHref: "dashboard", backLabel: t.dash.nav.home };
let drafts = new Set<string>();
const register = (id: string, active: boolean) => { if (active) drafts.add(id); else drafts.delete(id); };
const showModal = Object.getOwnPropertyDescriptor(HTMLDialogElement.prototype, "showModal");
beforeAll(() => Object.defineProperty(HTMLDialogElement.prototype, "showModal", { configurable: true, value(this: HTMLDialogElement) { this.setAttribute("open", ""); } }));
afterAll(() => { if (showModal) Object.defineProperty(HTMLDialogElement.prototype, "showModal", showModal); else Reflect.deleteProperty(HTMLDialogElement.prototype, "showModal"); });
beforeEach(() => { vi.resetAllMocks(); drafts = new Set(); });

it("P2-D-REMAINING protects snippet inputs and generation", async () => {
  let finish!: (value: unknown) => void;
  api.post.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<OrganizationDraftContext.Provider value={register}><IntegrationSnippetManager locale="en" labels={t.integrationSnippets} copyLabels={t.codeBlock} /></OrganizationDraftContext.Provider>);
  fireEvent.change(screen.getByLabelText(t.integrationSnippets.fields.registryURL), { target: { value: "https://registry.fixture.invalid" } });
  expect(drafts.size).toBe(1);
  fireEvent.click(screen.getByRole("button", { name: t.integrationSnippets.generate }));
  expect(drafts.size).toBe(1);
  await act(async () => { finish({ data: { snippets: [] }, response: { ok: true, status: 200 } }); });
  await waitFor(() => expect(drafts.size).toBe(0));
});

it("P2-D-REMAINING protects a new organization draft and submission", async () => {
  let finish!: (value: unknown) => void;
  api.post.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<OrganizationDraftContext.Provider value={register}><NewOrgForm locale="en" labels={labels} /></OrganizationDraftContext.Provider>);
  fireEvent.change(screen.getByLabelText(labels.orgName), { target: { value: "Alpha" } });
  fireEvent.change(screen.getByLabelText(labels.slug), { target: { value: "alpha" } });
  expect(drafts.size).toBe(1);
  fireEvent.click(screen.getByRole("button", { name: labels.submit }));
  expect(drafts.size).toBe(1);
  expect(screen.getByLabelText(labels.orgName)).toBeDisabled();
  expect(screen.getByLabelText(labels.slug)).toBeDisabled();
  await act(async () => { finish({ data: org, response: new Response(null, { status: 201 }) }); });
  await screen.findByRole("heading", { name: labels.successTitle });
  expect(drafts.size).toBe(0);
  expect(screen.getByRole("link", { name: `${labels.backLabel} →` })).toHaveAttribute("href", "/en/dashboard?org=org1");
});

it("P2-D-REMAINING protects certificate revocation while its confirmation is open", async () => {
  api.request.mockResolvedValue({ id: "cert1", subject: "Fixture", issuer: "Fixture CA", fingerprint: "ab", serial: "01", notBefore: "2026-01-01", notAfter: "2027-01-01", eku: [], chain: [], status: "active", approvalStatus: "active", signedReleases: [] });
  render(<OrganizationDraftContext.Provider value={register}><CertificateDetail id="cert1" orgs={[org]} orgID={org.id} locale="en" t={t.signingUI} /></OrganizationDraftContext.Provider>);
  fireEvent.click(await screen.findByRole("button", { name: t.signingUI.revokeCertificate }));
  expect(drafts.size).toBe(1);
  fireEvent.click(screen.getByRole("button", { name: t.signingUI.cancel }));
  expect(drafts.size).toBe(0);
});
