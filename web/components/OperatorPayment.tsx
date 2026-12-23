"use client";

import { useEffect, useRef, useState } from "react";
import type { components, operations } from "@/lib/api/management";
import { ApiError } from "@/lib/api/client";
import { operatorRequest, type OperatorAction } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { getDictionary, type Dictionary } from "@/lib/i18n";
import { validOperatorReason } from "./operatorReason";
import { Button } from "./Button";

type Payment = operations["lookupOperatorPayment"]["responses"][200]["content"]["application/json"];
type Receipt = components["schemas"]["OperatorPaymentCancellationReceipt"];
type Notice = "reasonInvalid" | "notFound" | "conflict" | "failed" | "unknown";
const uuidPattern = "[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}";
const operationIDPattern = new RegExp("^" + uuidPattern + "$");

function checkedReceipt(receipt: Receipt): Receipt {
  if (!receipt || typeof receipt.operationID !== "string" || !operationIDPattern.test(receipt.operationID) ||
      !["pending", "rejected", "provider_confirmed"].includes(receipt.paymentCancellationStatus)) {
    throw new Error("Invalid cancellation receipt");
  }
  return receipt;
}


export function OperatorPayment({ locale, operatorID, copy, canClose, disabled, onBusyChange }: {
  locale: string;
  operatorID: string;
  copy: Dictionary["operatorAuth"]["payment"];
  canClose?: boolean;
  disabled: boolean;
  onBusyChange: (busy: boolean) => void;
}) {
  const [payment, setPayment] = useState<Payment | null>(null);
  const [receipt, setReceipt] = useState<Receipt | null>(null);
  const [notice, setNotice] = useState<Notice | null>(null);
  const [busy, setBusy] = useState(false);
  const active = useRef<AbortController | null>(null);
  useEffect(() => () => {
    if (!active.current) return;
    active.current.abort();
    active.current = null;
    onBusyChange(false);
  }, [onBusyChange]);

  async function run(
    operation: (context: { signal: AbortSignal; expectedOperatorID: string }) => Promise<void>,
    failureNotice: (error: unknown) => Notice = () => "failed",
  ) {
    if (active.current || disabled) return;
    const controller = new AbortController();
    active.current = controller;
    setBusy(true);
    setNotice(null);
    onBusyChange(true);
    try { await operation({ signal: controller.signal, expectedOperatorID: operatorID }); }
    catch (error) {
      if (!controller.signal.aborted) setNotice(failureNotice(error));
    } finally {
      if (active.current === controller) {
        active.current = null;
        setBusy(false);
        onBusyChange(false);
      }
    }
  }

  function submit(action: OperatorAction) {
    let submitted = false;
    void run(async context => {
      const options = await operatorRequest<components["schemas"]["OperatorAuthenticationOptions"]>(
        locale, "/api/operator/auth/action/options", "POST", action, context);
      context.signal.throwIfAborted();
      if (options.userVerification !== "required") throw new Error("Operator user verification is required");
      const credential = await requestPasskeyAssertion(options, context.signal);
      context.signal.throwIfAborted();
      if (action.kind === "cancelPayment") setPayment(null);
      submitted = true;
      const result = await operatorRequest<Receipt>(locale, "/api/operator/auth/action", "POST", { action, locale, credential }, context);
      context.signal.throwIfAborted();
      const next = checkedReceipt(result);
      if (action.kind === "closePaymentCancellation" && next.operationID !== action.operationID) {
        throw new Error("Cancellation identity mismatch");
      }
      setPayment(null);
      setReceipt(next);
    }, error => {
      if (!submitted) return "failed";
      if (error instanceof ApiError && error.status === 404) return "notFound";
      if (error instanceof ApiError && error.status === 409) return "conflict";
      return "unknown";
    });
  }

  const pendingID = receipt?.paymentCancellationStatus === "pending" ? receipt.operationID : payment?.pendingOperationID;
  const money = new Intl.NumberFormat(locale, { style: "currency", currency: "KRW" });
  const lock = busy || disabled;
  const input = "sr-control min-h-12 w-full rounded-lg border border-line bg-bg px-3 text-ink";
  return <section id="operator-payment" aria-labelledby="operator-payment-title" className="space-y-4 rounded-[14px] border border-line bg-panel p-4 sm:p-6">
    <h2 id="operator-payment-title" className="text-lg font-bold text-ink">{copy.title}</h2>
    <form className="grid gap-3" onChange={() => { setPayment(null); setReceipt(null); setNotice(null); }} onSubmit={event => {
      event.preventDefault();
      const attemptID = String(new FormData(event.currentTarget).get("attemptID")).trim();
      void run(async context => {
        setPayment(null);
        setReceipt(null);
        const result = await operatorRequest<Payment>(locale, "/api/operator/auth/payment", "POST", { attemptID }, context);
        context.signal.throwIfAborted();
        if (result.attemptID.toLowerCase() !== attemptID.toLowerCase()) throw new Error("Payment identity mismatch");
        if (result.pendingOperationID !== undefined &&
            (typeof result.pendingOperationID !== "string" || !operationIDPattern.test(result.pendingOperationID))) {
          throw new Error("Invalid pending cancellation operation ID");
        }
        setPayment(result);
      });
    }}>
      <label className="grid gap-1 text-sm">{copy.attempt}
        <input name="attemptID" className={input} required disabled={lock} maxLength={36}
          pattern={uuidPattern} />
      </label>
      <Button type="submit" variant="secondary" className="justify-self-start" disabled={lock}>{copy.lookup}</Button>
    </form>
    {payment && <dl className="grid gap-2 border-t border-line pt-4 text-sm">
      <div><dt>{copy.organization}</dt><dd className="break-all">{payment.organizationID}</dd></div>
      <div><dt>{copy.balance}</dt><dd>{payment.balanceWon === undefined ? "—" : money.format(payment.balanceWon)}</dd></div>
      <div><dt>{copy.status}</dt><dd>{payment.paymentStatus}</dd></div>
    </dl>}
    {payment?.cancellationEnabled && payment.balanceWon !== undefined && !receipt && <form className="grid gap-3" onSubmit={event => {
      event.preventDefault();
      const fields = new FormData(event.currentTarget);
      const amount = Number(fields.get("amount"));
      const reason = String(fields.get("reason"));
      const balance = payment.balanceWon;
      if (!Number.isSafeInteger(amount) || amount < 1 || balance === undefined || amount > balance) return;
      if (!validOperatorReason(reason)) return setNotice("reasonInvalid");
      const action: OperatorAction = { kind: "cancelPayment", attemptID: payment.attemptID,
        amount: String(amount), expectedBalance: String(balance), reason: reason.trim() };
      submit(action);
    }}>
      <label className="grid gap-1 text-sm">{copy.amount}
        <input name="amount" className={input} type="number" min={1} max={payment.balanceWon} step={1} required disabled={lock} />
      </label>
      <label className="grid gap-1 text-sm">{copy.reason}
        <input name="reason" className={input} required maxLength={500} disabled={lock}
          onInvalid={() => setNotice("reasonInvalid")}
          onChange={event => { if (notice === "reasonInvalid" && validOperatorReason(event.target.value)) setNotice(null); }} />
      </label>
      <Button type="submit" className="justify-self-start" disabled={lock}>{copy.cancel}</Button>
    </form>}
    {receipt && <p role="status">{copy[receipt.paymentCancellationStatus]}</p>}
    {(receipt?.operationID ?? pendingID) && <dl className="grid gap-1 text-sm">
      <dt>{copy.operationID}</dt>
      <dd className="break-all font-mono">{receipt?.operationID ?? pendingID}</dd>
    </dl>}
    {pendingID && <Button variant="secondary" disabled={lock} onClick={() => {
      void run(async context => {
        const result = await operatorRequest<Receipt>(locale, "/api/operator/auth/payment/reconcile", "POST", { operationID: pendingID }, context);
        context.signal.throwIfAborted();
        const receipt = checkedReceipt(result);
        if (receipt.operationID !== pendingID) throw new Error("Cancellation identity mismatch");
        setReceipt(receipt);
        setPayment(null);
      });
    }}>{copy.reconcile}</Button>}
    {canClose && pendingID && <form className="grid gap-3" key={pendingID} onSubmit={event => {
      event.preventDefault();
      const reason = String(new FormData(event.currentTarget).get("reason"));
      if (!validOperatorReason(reason)) return setNotice("reasonInvalid");
      submit({ kind: "closePaymentCancellation", operationID: pendingID, reason: reason.trim() });
    }}>
      <p className="text-sm">{copy.closeHelp}</p>
      <label className="grid gap-1 text-sm">{copy.closeReason}
        <input name="reason" className={input} required maxLength={500} disabled={lock}
          onInvalid={() => setNotice("reasonInvalid")}
          onChange={event => { if (notice === "reasonInvalid" && validOperatorReason(event.target.value)) setNotice(null); }} />
      </label>
      <Button type="submit" className="justify-self-start" disabled={lock}>{copy.close}</Button>
    </form>}
    {busy && <p role="status">{copy.working}</p>}
    {notice && <p role="alert">{notice === "reasonInvalid" ? getDictionary(locale).operatorAuth.reasonInvalid : copy[notice]}</p>}
  </section>;
}
