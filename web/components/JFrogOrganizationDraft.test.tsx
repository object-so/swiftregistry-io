import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import type { ReactNode } from "react";
import { beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { selectOption } from "@/test/select-option";
import { JFrogManager } from "./JFrogManager";
import { OrganizationDraftContext } from "./OrganizationDraft";

const api = vi.hoisted(() => ({ get: vi.fn(), post: vi.fn(), remove: vi.fn() }));
vi.mock("@/lib/api/client", async original => ({ ...await original<typeof import("@/lib/api/client")>(),
  createManagementClient: () => ({ GET: api.get, POST: api.post, DELETE: api.remove }),
}));

const dictionary = getDictionary("en");
const t = dictionary.jfrogIntegration;
const org = { id: "00000000-0000-0000-0000-0000000000a1", name: "Alpha", slug: "alpha", role: "owner" as const };
const item = { id: "fixture-integration", organizationID: org.id, name: "Alpha Swift", baseURL: "https://jfrog.fixture.invalid/swift", repositoryKey: "swift", storeType: "virtual", authReference: { kind: "environmentVariable", identifier: "FIXTURE_TOKEN_REFERENCE" } };
const result = (data: unknown) => ({ data, response: new Response(null, { status: 200 }) });

beforeEach(() => {
  vi.resetAllMocks();
  api.get.mockImplementation(async (path: string) => result(path.endsWith("/config") ? { registries: "{}" } : path.endsWith("/sync") ? { state: "idle" } : []));
  api.post.mockResolvedValue(result({ status: "ok", authenticated: true }));
});

function guarded(children: ReactNode) {
  const active = new Set<string>();
  const register = (id: string, dirty: boolean) => { if (dirty) active.add(id); else active.delete(id); };
  return { ...render(<OrganizationDraftContext.Provider value={register}>{children}</OrganizationDraftContext.Provider>), active };
}
function manager() {
  return <JFrogManager locale="en" orgs={[org]} labels={t} copyLabels={dictionary.codeBlock} />;
}

it("P2-D-JFROG protects a creation draft and releases it on unmount", async () => {
  const view = guarded(manager());
  await waitFor(() => expect(screen.getByRole("button", { name: t.create })).toBeEnabled());
  fireEvent.change(screen.getByLabelText(t.fields.name), { target: { value: "Unsaved integration" } });
  expect(view.active.size).toBeGreaterThan(0);
  view.unmount();
  expect(view.active.size).toBe(0);
  expect(api.post).not.toHaveBeenCalled();
});

it("P2-D-JFROG tracks a custom-select draft and clears it when restored to its default", async () => {
  const view = guarded(manager());
  await waitFor(() => expect(screen.getByRole("button", { name: t.create })).toBeEnabled());
  selectOption(screen.getByRole("combobox", { name: t.fields.storeType }), t.storeTypes.remote);
  expect(view.active.size).toBeGreaterThan(0);
  selectOption(screen.getByRole("combobox", { name: t.fields.storeType }), t.storeTypes.virtual);
  expect(view.active.size).toBe(0);
});

it("P2-D-JFROG protects a probe token without retaining it after the original-organization request", async () => {
  api.get.mockImplementation(async (path: string) => result(path.endsWith("/config") ? { registries: "{}" } : path.endsWith("/sync") ? { state: "idle" } : [item]));
  const view = guarded(manager());
  const input = await screen.findByLabelText(t.token);
  fireEvent.change(input, { target: { value: "fixture-probe-token" } });
  expect(view.active.size).toBeGreaterThan(0);
  fireEvent.click(screen.getByRole("button", { name: t.test }));
  await screen.findByText(t.results.ok);
  await waitFor(() => expect(view.active.size).toBe(0));
  expect(input).toHaveValue("");
  expect(document.body.innerHTML).not.toContain("fixture-probe-token");
  expect(api.post).toHaveBeenCalledWith("/api/orgs/{id}/integrations/jfrog/{integrationId}/test-connection", {
    params: { path: { id: org.id, integrationId: item.id } }, body: { token: "fixture-probe-token" },
  });
});
