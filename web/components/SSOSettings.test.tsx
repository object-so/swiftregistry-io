import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, expect, it, vi } from "vitest";
import { accountRequest } from "@/lib/api/account";
import { ApiError } from "@/lib/api/client";
import { getDictionary } from "@/lib/i18n";
import { OrganizationDraftContext } from "./OrganizationDraft";
import { SSOSettings, type SSOConfiguration } from "./SSOSettings";

vi.mock("@/lib/api/account", () => ({ accountRequest: vi.fn() }));
const request = vi.mocked(accountRequest);
const initial: SSOConfiguration = {protocol:"oidc",enabled:true,enforced:false,issuer:"https://idp.example.test",
  discovery_url:"https://idp.example.test/discovery",client_id:"registry",allowed_domains:["example.test"],has_client_secret:true};
beforeEach(()=>{request.mockReset();});

it.each(["ko","en","ja"] as const)("%s preserves the SSO draft and localizes missing owner preparation", async locale=>{
  const t=getDictionary(locale).sso, active=new Set<string>();
  request.mockRejectedValueOnce(new ApiError(409,{type:"https://swiftregistry.io/problems/sso-emergency-preparation-required",detail:"untrusted-provider-detail"}));
  const view=render(<OrganizationDraftContext.Provider value={(id,dirty)=>{if(dirty)active.add(id);else active.delete(id);}}>
    <SSOSettings locale={locale} orgID="org-a" initial={initial} labels={t}/>
  </OrganizationDraftContext.Provider>);
  fireEvent.click(screen.getByRole("button",{name:t.configure}));
  const client=view.container.querySelector<HTMLInputElement>('[name="client_id"]')!;
  const secret=view.container.querySelector<HTMLInputElement>('[name="client_secret"]')!;
  fireEvent.change(client,{target:{value:"new-client"}});fireEvent.change(secret,{target:{value:"fixture-new-secret"}});
  fireEvent.click(screen.getByRole("checkbox",{name:t.enforce}));
  expect(screen.getByText(t.emergencyPreparation)).toBeVisible();
  expect(screen.getAllByRole("link",{name:t.account}).some(link=>link.getAttribute("href")===`/${locale}/account`)).toBe(true);
  fireEvent.click(screen.getByRole("button",{name:t.save}));
  expect(await screen.findByRole("alert")).toHaveTextContent(t.preparationRequired);
  expect(client).toHaveValue("new-client");expect(secret).toHaveValue("fixture-new-secret");
  expect(screen.getByRole("checkbox",{name:t.enforce})).toBeChecked();expect(active.size).toBeGreaterThan(0);
  expect(screen.queryByText("untrusted-provider-detail")).not.toBeInTheDocument();
  await waitFor(()=>expect(screen.getByRole("button",{name:t.save})).not.toBeDisabled());
});

it("distinguishes a changed owner roster from missing preparation", async()=>{
  const t=getDictionary("en").sso;
  request.mockRejectedValueOnce(new ApiError(409,{type:"https://swiftregistry.io/problems/organization-owners-changed"}));
  render(<SSOSettings locale="en" orgID="org-a" initial={initial} labels={t}/>);
  fireEvent.click(screen.getByRole("button",{name:t.configure}));fireEvent.click(screen.getByRole("button",{name:t.save}));
  expect(await screen.findByRole("alert")).toHaveTextContent(t.ownersChanged);
});

it("allows an already-enforced configuration repair to save without inventing a client-side enrollment gate",async()=>{
  const t=getDictionary("en").sso, config={...initial,enforced:true}, saved={...config,client_id:"repaired"};
  request.mockResolvedValueOnce(saved);
  const view=render(<SSOSettings locale="en" orgID="org-a" initial={config} labels={t}/>);
  fireEvent.click(screen.getByRole("button",{name:t.configure}));
  fireEvent.change(view.container.querySelector('[name="client_id"]')!,{target:{value:"repaired"}});
  fireEvent.click(screen.getByRole("button",{name:t.save}));
  expect(await screen.findByRole("status")).toHaveTextContent(t.saved);
  expect(request).toHaveBeenCalledExactlyOnceWith("en","/api/orgs/org-a/sso","PUT",expect.objectContaining({enforced:true,client_id:"repaired"}));
});

it("limits only the client ID to 256", () => {
  const t = getDictionary("en").sso;
  const view = render(<SSOSettings locale="en" orgID="org-a" initial={initial} labels={t} />);
  fireEvent.click(screen.getByRole("button", { name: t.configure }));
  expect(view.container.querySelector('[name="client_id"]')).toHaveAttribute("maxlength", "256");
  expect(view.container.querySelector('[name="issuer"]')).toHaveAttribute("maxlength", "2048");
  expect(view.container.querySelector('[name="discovery_url"]')).toHaveAttribute("maxlength", "4096");
});
