import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { operatorRequest } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import en from "@/messages/en.json";
import { OperatorPayment } from "./OperatorPayment";

vi.mock("@/lib/api/operator", () => ({ operatorRequest: vi.fn() }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyAssertion: vi.fn() }));

const copy = en.operatorAuth.payment;
const operatorID = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa";
const attemptID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
const operationID = "cccccccc-cccc-cccc-cccc-cccccccccccc";

it.each([100, 900])("binds and reconciles a cancellation of %d won", async amount => {
  const request = vi.mocked(operatorRequest);
  request.mockReset().mockResolvedValueOnce({ attemptID, organizationID: operatorID, balanceWon: 900, cancellationEnabled: true })
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "pending" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "provider_confirmed" });
  const credential = {} as Awaited<ReturnType<typeof requestPasskeyAssertion>>;
  vi.mocked(requestPasskeyAssertion).mockResolvedValueOnce(credential);
  render(<OperatorPayment locale="en" operatorID={operatorID} copy={copy} disabled={false} onBusyChange={() => {}} />);
  fireEvent.change(screen.getByLabelText(copy.attempt), { target: { value: attemptID } });
  fireEvent.click(screen.getByRole("button", { name: copy.lookup }));
  fireEvent.change(await screen.findByLabelText(copy.amount), { target: { value: String(amount) } });
  fireEvent.change(screen.getByLabelText(copy.reason), { target: { value: "Approved refund" } });
  fireEvent.click(screen.getByRole("button", { name: copy.cancel }));
  await screen.findByText(copy.pending);
  const action = { kind: "cancelPayment", attemptID, amount: String(amount), expectedBalance: "900", reason: "Approved refund" };
  const context = expect.objectContaining({ expectedOperatorID: operatorID });
  expect(request).toHaveBeenNthCalledWith(2, "en", "/api/operator/auth/action/options", "POST", action, context);
  expect(request).toHaveBeenNthCalledWith(3, "en", "/api/operator/auth/action", "POST", { action, locale: "en", credential }, context);
  expect(screen.queryByRole("button", { name: copy.cancel })).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: copy.reconcile }));
  await screen.findByText(copy.provider_confirmed);
  expect(request).toHaveBeenNthCalledWith(4, "en", "/api/operator/auth/payment/reconcile", "POST", { operationID }, context);
});
