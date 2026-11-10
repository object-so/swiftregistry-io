import { render, screen, waitFor } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { SigningManager } from "./SigningManager";

const get = vi.hoisted(() => vi.fn());
vi.mock("@/lib/api/client", () => ({ createManagementClient: () => ({ GET: get }) }));
const orgs = [{ id: "org1", name: "Alpha", slug: "alpha", role: "owner" as const }, { id: "org2", name: "Beta", slug: "beta", role: "owner" as const }];
const t = getDictionary("en").signingUI;
beforeEach(() => { get.mockReset(); get.mockResolvedValue({ data: [], response: { ok: true, status: 200 } }); sessionStorage.clear(); });

it("P2-D-SIGNING does not choose a stored organization without explicit selection", () => {
  sessionStorage.setItem("signing.org", "org2");
  render(<SigningManager locale="en" labels={t} orgs={orgs} view="certificates" />);
  expect(screen.getByText(t.noOrg)).toBeInTheDocument();
  expect(get).not.toHaveBeenCalled();
});
it("P2-D-SIGNING invalid explicit selection cannot fall back to a single membership", () => {
  render(<SigningManager locale="en" labels={t} orgs={[orgs[0]]} initialOrg="unknown" view="certificates" />);
  expect(screen.getByText(t.noOrg)).toBeInTheDocument();
  expect(get).not.toHaveBeenCalled();
});
it("P2-D-SIGNING uses the page selection without rewriting URL or tab storage", async () => {
  sessionStorage.setItem("signing.org", "org2");
  const replace = vi.spyOn(window.history, "replaceState");
  render(<SigningManager locale="en" labels={t} orgs={orgs} initialOrg="org1" view="certificates" />);
  await screen.findByRole("region", { name: t.certificates });
  await waitFor(() => expect(get).toHaveBeenCalled());
  expect(get.mock.calls.every(([, options]) => options.params.path.id === "org1")).toBe(true);
  expect(replace).not.toHaveBeenCalled();
  expect(sessionStorage.getItem("signing.org")).toBe("org2");
  expect(screen.queryByRole("combobox", { name: t.organization })).not.toBeInTheDocument();
  replace.mockRestore();
});
