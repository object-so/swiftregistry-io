import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import { ApiError } from "@/lib/api/client";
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

const payment = { attemptID, organizationID: operatorID, balanceWon: 900, cancellationEnabled: true };
const credential = {} as Awaited<ReturnType<typeof requestPasskeyAssertion>>;

function lookupPayment(canClose = false) {
  render(<OperatorPayment canClose={canClose} locale="en" operatorID={operatorID} copy={copy} disabled={false} onBusyChange={() => {}} />);
  fireEvent.change(screen.getByLabelText(copy.attempt), { target: { value: attemptID } });
  fireEvent.click(screen.getByRole("button", { name: copy.lookup }));
}

async function submitCancellation(amount: number) {
  fireEvent.change(await screen.findByLabelText(copy.amount), { target: { value: String(amount) } });
  fireEvent.change(screen.getByLabelText(copy.reason), { target: { value: "Approved refund" } });
  fireEvent.click(screen.getByRole("button", { name: copy.cancel }));
}


it.each([false, true])("explains invalid payment reasons (closure %s)", async close => {
  const request = vi.mocked(operatorRequest).mockReset();
  request.mockResolvedValueOnce(close ? { ...payment, cancellationEnabled: false, pendingOperationID: operationID } : payment);
  lookupPayment(close);
  const field = await screen.findByLabelText(close ? copy.closeReason : copy.reason);
  if (!close) fireEvent.change(screen.getByLabelText(copy.amount), { target: { value: "100" } });
  for (const value of ["가".repeat(167), "   ", "a\tb", ""]) {
    fireEvent.change(field, { target: { value } });
    fireEvent.click(screen.getByRole("button", { name: close ? copy.close : copy.cancel }));
    expect(screen.getByRole("alert")).toHaveTextContent("500");
    expect(request).toHaveBeenCalledTimes(1);
    fireEvent.change(field, { target: { value: "a".repeat(500) } });
    expect(screen.queryByRole("alert")).toBeNull();
  }
});

it.each([100, 900])("binds and reconciles a cancellation of %d won", async amount => {
  const request = vi.mocked(operatorRequest);
  request.mockReset().mockResolvedValueOnce(payment)
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "pending" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "provider_confirmed" });
  vi.mocked(requestPasskeyAssertion).mockReset().mockResolvedValueOnce(credential);
  lookupPayment();
  await submitCancellation(amount);
  await screen.findByText(copy.pending);
  expect(screen.getByText(copy.operationID)).toBeInTheDocument();
  expect(screen.getByText(operationID)).toBeInTheDocument();
  const action = { kind: "cancelPayment", attemptID, amount: String(amount), expectedBalance: "900", reason: "Approved refund" };
  const context = expect.objectContaining({ expectedOperatorID: operatorID });
  expect(request).toHaveBeenNthCalledWith(2, "en", "/api/operator/auth/action/options", "POST", action, context);
  expect(request).toHaveBeenNthCalledWith(3, "en", "/api/operator/auth/action", "POST", { action, locale: "en", credential }, context);
  expect(screen.queryByRole("button", { name: copy.cancel })).toBeNull();
  fireEvent.click(screen.getByRole("button", { name: copy.reconcile }));
  await screen.findByText(copy.provider_confirmed);
  expect(screen.getByText(operationID)).toBeInTheDocument();
  expect(request).toHaveBeenNthCalledWith(4, "en", "/api/operator/auth/payment/reconcile", "POST", { operationID }, context);
});

it.each(["options", "passkey"])("reports failure before submitting a cancellation when %s fails", async step => {
  const request = vi.mocked(operatorRequest).mockReset().mockResolvedValueOnce(payment);
  const assertion = vi.mocked(requestPasskeyAssertion).mockReset();
  if (step === "options") request.mockRejectedValueOnce(new Error("options unavailable"));
  else {
    request.mockResolvedValueOnce({ userVerification: "required" });
    assertion.mockRejectedValueOnce(new DOMException("Passkey prompt canceled", "NotAllowedError"));
  }

  lookupPayment();
  await submitCancellation(100);

  expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
  expect(screen.getByRole("alert")).not.toHaveTextContent(copy.unknown);
  expect(screen.getByRole("button", { name: copy.cancel })).toBeEnabled();
  expect(request.mock.calls.map(args => args[1])).toEqual([
    "/api/operator/auth/payment", "/api/operator/auth/action/options",
  ]);
});

it.each([
  ["lost", undefined],
  ["missing operation ID", { paymentCancellationStatus: "pending" }],
  ["invalid operation ID", { operationID: "not-a-uuid", paymentCancellationStatus: "pending" }],
  ["unrecognized status", { operationID, paymentCancellationStatus: "unrecognized" }],
])("requires lookup rather than resubmitting after a %s cancellation response", async (kind, response) => {
  const request = vi.mocked(operatorRequest).mockReset().mockResolvedValueOnce(payment)
    .mockResolvedValueOnce({ userVerification: "required" });
  if (kind === "lost") request.mockRejectedValueOnce(new Error("response lost"));
  else request.mockResolvedValueOnce(response);
  request.mockResolvedValueOnce({ ...payment, cancellationEnabled: false, pendingOperationID: operationID })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "provider_confirmed" });
  vi.mocked(requestPasskeyAssertion).mockReset().mockResolvedValueOnce(credential);

  lookupPayment();
  await submitCancellation(100);

  expect(await screen.findByRole("alert")).toHaveTextContent(copy.unknown);
  expect(screen.queryByRole("button", { name: copy.cancel })).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: copy.reconcile })).not.toBeInTheDocument();
  fireEvent.click(screen.getByRole("button", { name: copy.lookup }));
  const reconcile = await screen.findByRole("button", { name: copy.reconcile });
  expect(screen.getByText(operationID)).toBeInTheDocument();
  fireEvent.click(reconcile);
  await screen.findByText(copy.provider_confirmed);
  expect(request.mock.calls.map(args => args[1])).toEqual([
    "/api/operator/auth/payment", "/api/operator/auth/action/options", "/api/operator/auth/action",
    "/api/operator/auth/payment", "/api/operator/auth/payment/reconcile",
  ]);
});

it("keeps reconciliation available after an invalid receipt for the current operation", async () => {
  const request = vi.mocked(operatorRequest).mockReset()
    .mockResolvedValueOnce({ ...payment, cancellationEnabled: false, pendingOperationID: operationID })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "unrecognized" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "provider_confirmed" });

  lookupPayment();
  const reconcile = await screen.findByRole("button", { name: copy.reconcile });
  fireEvent.click(reconcile);

  expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
  expect(screen.getByRole("button", { name: copy.reconcile })).toBeEnabled();
  fireEvent.click(screen.getByRole("button", { name: copy.reconcile }));
  await screen.findByText(copy.provider_confirmed);
  expect(request.mock.calls.map(args => args[1])).toEqual([
    "/api/operator/auth/payment", "/api/operator/auth/payment/reconcile", "/api/operator/auth/payment/reconcile",
  ]);
});

it("shows a valid refusal receipt without allowing another cancellation before lookup", async () => {
  const request = vi.mocked(operatorRequest).mockReset().mockResolvedValueOnce(payment)
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockResolvedValueOnce({ operationID, paymentCancellationStatus: "rejected" });
  vi.mocked(requestPasskeyAssertion).mockReset().mockResolvedValueOnce(credential);

  lookupPayment();
  await submitCancellation(100);

  await screen.findByText(copy.rejected);
  expect(screen.getByRole("status")).toHaveTextContent(copy.rejected);
  expect(screen.queryByRole("alert")).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: copy.cancel })).not.toBeInTheDocument();
  expect(screen.getByRole("button", { name: copy.lookup })).toBeEnabled();
  expect(request).toHaveBeenCalledTimes(3);
});

it("rejects non-string operation IDs returned by payment lookup", async () => {
  const request = vi.mocked(operatorRequest).mockReset()
    .mockResolvedValueOnce({ ...payment, pendingOperationID: [operationID] });

  lookupPayment();

  expect(await screen.findByRole("alert")).toHaveTextContent(copy.failed);
  expect(screen.queryByText(operationID)).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: copy.reconcile })).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: copy.cancel })).not.toBeInTheDocument();
  expect(request).toHaveBeenCalledTimes(1);
});

it.each([404, 409])("shows definite rejection for closure HTTP %d", async status => {
  const request = vi.mocked(operatorRequest);
  request.mockReset().mockResolvedValueOnce({ ...payment, cancellationEnabled: false, pendingOperationID: operationID })
    .mockResolvedValueOnce({ userVerification: "required" }).mockRejectedValueOnce(new ApiError(status, undefined));
  vi.mocked(requestPasskeyAssertion).mockReset().mockResolvedValueOnce(credential);
  lookupPayment(true);
  fireEvent.change(await screen.findByLabelText(copy.closeReason), { target: { value: "Reviewed" } });
  fireEvent.click(screen.getByRole("button", { name: copy.close }));
  expect((await screen.findByRole("alert")).textContent).toBe(status === 404 ? copy.notFound : copy.conflict);
  expect(request.mock.calls[1][3]).toEqual({ kind: "closePaymentCancellation", operationID, reason: "Reviewed" });
  expect(screen.queryByText(copy.unknown)).toBeNull();
});

it("keeps reconciliation available without closure permission", async () => {
  vi.mocked(operatorRequest).mockReset().mockResolvedValueOnce({ ...payment, cancellationEnabled: false, pendingOperationID: operationID });
  lookupPayment();
  expect(await screen.findByRole("button", { name: copy.reconcile })).toBeTruthy();
  expect(screen.queryByLabelText(copy.closeReason)).toBeNull();
  expect(screen.queryByRole("button", { name: copy.close })).toBeNull();
});
