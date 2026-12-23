import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { operatorRequest } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import en from "@/messages/en.json";
import { OperatorReleaseQuarantine } from "./OperatorReleaseQuarantine";

vi.mock("@/lib/api/operator", () => ({ operatorRequest: vi.fn() }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyAssertion: vi.fn() }));

const operatorID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
const releaseID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const target = { scope: "demo", name: "example", version: "1.0.0", releaseID, quarantined: false };

it("explains invalid quarantine reasons", async () => {
  vi.mocked(operatorRequest).mockReset().mockResolvedValueOnce(target);
  const copy = en.operatorAuth.releaseQuarantine;
  render(<OperatorReleaseQuarantine locale="en" operatorID={operatorID} disabled={false}
    onBusyChange={() => {}} copy={copy} />);
  for (const field of ["scope", "name", "version"] as const) {
    fireEvent.change(screen.getByLabelText(copy[field]), { target: { value: target[field] } });
  }
  fireEvent.click(screen.getByRole("button", { name: "Find release" }));
  fireEvent.change(await screen.findByLabelText(copy.reason), { target: { value: "가".repeat(167) } });
  expect(screen.getByRole("alert")).toHaveTextContent("500");
  expect(screen.getByRole("button", { name: "Quarantine with passkey" })).toBeDisabled();
  fireEvent.change(screen.getByLabelText(copy.reason), { target: { value: "" } });
  expect(screen.getByRole("alert")).toHaveTextContent("500");
  expect(screen.getByRole("button", { name: "Quarantine with passkey" })).toBeDisabled();
});

it.each([false, true])("confirms the exact release and reloads after an uncertain result (%s)", async unknown => {
  const request = vi.mocked(operatorRequest);
  request.mockReset();
  request.mockResolvedValueOnce(target).mockResolvedValueOnce({ userVerification: "required" });
  if (unknown) request.mockRejectedValueOnce(new Error("response lost"));
  else request.mockResolvedValueOnce({ releaseID, quarantined: true });
  const credential = {} as Awaited<ReturnType<typeof requestPasskeyAssertion>>;
  vi.mocked(requestPasskeyAssertion).mockResolvedValueOnce(credential);
  render(<OperatorReleaseQuarantine locale="en" operatorID={operatorID} disabled={false}
    onBusyChange={() => {}} copy={en.operatorAuth.releaseQuarantine} />);
  fireEvent.change(screen.getByLabelText("Scope"), { target: { value: target.scope } });
  fireEvent.change(screen.getByLabelText("Package"), { target: { value: target.name } });
  fireEvent.change(screen.getByLabelText("Version"), { target: { value: target.version } });
  fireEvent.click(screen.getByRole("button", { name: "Find release" }));
  await screen.findByText("demo.example · 1.0.0");
  const button = screen.getByRole("button", { name: "Quarantine with passkey" });
  expect(button).toBeDisabled();
  fireEvent.change(screen.getByLabelText("Reason for this action"), { target: { value: "Investigate release" } });
  fireEvent.click(button);
  const action = { kind: "quarantineRelease", releaseID, reason: "Investigate release" };
  const context = expect.objectContaining({ expectedOperatorID: operatorID, signal: expect.any(AbortSignal) });
  await waitFor(() => expect(request).toHaveBeenCalledTimes(3));
  expect(request).toHaveBeenNthCalledWith(2, "en", "/api/operator/auth/action/options", "POST", action, context);
  expect(request).toHaveBeenNthCalledWith(3, "en", "/api/operator/auth/action", "POST", { action, credential, locale: "en" }, context);
  if (unknown) {
    expect(await screen.findByRole("alert")).toHaveTextContent("Find the release again");
    expect(screen.queryByRole("button", { name: "Quarantine with passkey" })).toBeNull();
  } else {
    expect(await screen.findByRole("status")).toHaveTextContent("Release status updated");
    expect(screen.getByRole("button", { name: "Restore with passkey" })).toBeDisabled();
  }
});
