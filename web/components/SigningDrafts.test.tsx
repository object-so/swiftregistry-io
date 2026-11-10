import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { OrganizationDraftContext } from "./OrganizationDraft";
import { SigningManager } from "./SigningManager";
import { ReleaseLifecycle } from "./ReleaseLifecycle";

const api = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn(), put: vi.fn(), patch: vi.fn() }));
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ GET: api.get, POST: api.post, PUT: api.put, PATCH: api.patch }) }));
const t = getDictionary("en").signingUI;
const org = { id: "org1", slug: "alpha", name: "Alpha", role: "owner" as const };
const result = (data: unknown) => ({ data, response: { ok: true, status: 200 } });
let drafts = new Set<string>();
const register = (id: string, active: boolean) => { if (active) drafts.add(id); else drafts.delete(id); };
beforeEach(() => { vi.resetAllMocks(); drafts = new Set(); api.get.mockResolvedValue(result([])); api.post.mockResolvedValue(result({})); });

it("P2-D-SIGNFORM protects certificate input and its pending submission", async () => {
  let finish!: (value: unknown) => void;
  api.post.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<OrganizationDraftContext.Provider value={register}><SigningManager locale="en" labels={t} orgs={[org]} initialOrg={org.id} view="certificates" /></OrganizationDraftContext.Provider>);
  await screen.findByRole("region", { name: t.certificates });
  fireEvent.change(screen.getByLabelText(t.pem), { target: { value: "fixture certificate" } });
  expect(drafts.size).toBe(1);
  fireEvent.click(screen.getByRole("button", { name: t.create }));
  expect(drafts.size).toBe(1);
  await act(async () => { finish(result({})); });
  await waitFor(() => expect(drafts.size).toBe(0));
});

it("P2-D-SIGNFORM protects policy edits and clears the guard after saving", async () => {
  api.get.mockImplementation((path: string) => Promise.resolve(result(path.endsWith("/signing-policy") ? { policy: null } : [])));
  let finish!: (value: unknown) => void;
  api.put.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<OrganizationDraftContext.Provider value={register}><SigningManager locale="en" labels={t} orgs={[org]} initialOrg={org.id} view="overview" /></OrganizationDraftContext.Provider>);
  fireEvent.change(await screen.findByLabelText(t.scope), { target: { value: "alpha" } });
  fireEvent.change(screen.getByLabelText(t.package), { target: { value: "kit" } });
  fireEvent.click(screen.getByRole("button", { name: t.load }));
  const required = await screen.findByLabelText(t.requireSignature);
  expect(drafts.size).toBe(0);
  fireEvent.click(required);
  expect(drafts.size).toBe(1);
  fireEvent.click(screen.getByRole("button", { name: t.save }));
  expect(drafts.size).toBe(1);
  await act(async () => { finish(result({ policy: { requireSignature: true, enforcement: "warn", allowedSigners: [] } })); });
  await waitFor(() => expect(drafts.size).toBe(0));
});

it("P2-D-SIGNFORM protects release coordinates and pending lookup", async () => {
  let finish!: (value: unknown) => void;
  api.get.mockReturnValueOnce(new Promise(resolve => { finish = resolve; }));
  render(<OrganizationDraftContext.Provider value={register}><ReleaseLifecycle orgID={org.id} owner locale="en" labels={t} /></OrganizationDraftContext.Provider>);
  fireEvent.change(screen.getByLabelText(t.lifecycle.scope), { target: { value: "alpha" } });
  expect(drafts.size).toBe(1);
  fireEvent.change(screen.getByLabelText(t.lifecycle.name), { target: { value: "kit" } });
  fireEvent.change(screen.getByLabelText(t.lifecycle.version), { target: { value: "1.0.0" } });
  fireEvent.click(screen.getByRole("button", { name: t.lifecycle.load }));
  expect(drafts.size).toBe(1);
  await act(async () => { finish(result({ scope: "alpha", name: "kit", version: "1.0.0", isYanked: false })); });
  await waitFor(() => expect(drafts.size).toBe(0));
});
