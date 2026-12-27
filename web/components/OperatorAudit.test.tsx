import "@testing-library/jest-dom/vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { beforeEach, it, expect, vi } from "vitest";
import ko from "@/messages/ko.json";
import { ApiError } from "@/lib/api/client";
import { operatorRequest } from "@/lib/api/operator";
import { requestPasskeyAssertion } from "@/lib/auth/passkeys";
import { OperatorAudit } from "./OperatorAudit";

vi.mock("@/lib/api/operator", () => ({ operatorRequest: vi.fn() }));
vi.mock("@/lib/auth/passkeys", () => ({ requestPasskeyAssertion: vi.fn() }));

const labels = ko.operatorAuth.audit;

beforeEach(() => {
  vi.mocked(operatorRequest).mockReset();
  vi.mocked(requestPasskeyAssertion).mockReset();
});

it("shows a permitted audit reader the log without an export form", async () => {
  vi.mocked(operatorRequest).mockResolvedValueOnce([{
    id: "audit-fixture", action: "fixture.audit", outcome: "success", createdAt: "2026-11-21T00:00:00Z",
  }]);
  render(<OperatorAudit locale="ko" operatorID="audit-reader" labels={labels} canExport={false} />);
  expect(await screen.findByText("fixture.audit")).toBeInTheDocument();
  expect(screen.queryByRole("button", { name: labels.download })).not.toBeInTheDocument();
  expect(operatorRequest).toHaveBeenCalledWith("ko", "/api/operator/auth/audit", "GET", undefined,
    expect.objectContaining({ expectedOperatorID: "audit-reader" }));
});

it("applies the exact audit filters and shows an empty search result", async () => {
  vi.mocked(operatorRequest).mockResolvedValueOnce([]).mockResolvedValueOnce([]);
  const subjectID = "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb";
  render(<OperatorAudit locale="ko" operatorID="audit-reader" labels={labels} canExport={false} />);
  await screen.findByText(labels.empty);
  fireEvent.change(screen.getByLabelText(labels.searchAction), { target: { value: "operator.release.quarantined" } });
  fireEvent.change(screen.getByLabelText(labels.searchSubject), { target: { value: subjectID } });
  fireEvent.click(screen.getByRole("button", { name: labels.search }));
  await screen.findByText(labels.searchEmpty);
  expect(operatorRequest).toHaveBeenLastCalledWith("ko", "/api/operator/auth/audit", "GET", undefined,
    expect.objectContaining({ auditSearch: { action: "operator.release.quarantined", subjectID }, expectedOperatorID: "audit-reader" }));
});

it("clears the table and export form when the server denies the audit request", async () => {
  vi.mocked(operatorRequest).mockRejectedValueOnce(new ApiError(403, {}));
  render(<OperatorAudit locale="ko" operatorID="revoked-fixture" labels={labels} canExport />);
  expect(await screen.findByRole("alert")).toHaveTextContent(labels.denied);
  expect(screen.queryByRole("table")).not.toBeInTheDocument();
  expect(screen.queryByRole("button", { name: labels.download })).not.toBeInTheDocument();
});

it("explains invalid export reasons", async () => {
  vi.mocked(operatorRequest).mockResolvedValueOnce([]);
  render(<OperatorAudit locale="ko" operatorID="operator-fixture" labels={labels} canExport />);
  await screen.findByText(labels.empty);
  fireEvent.change(screen.getByLabelText(labels.exportReason), { target: { value: "a\tb" } });
  expect(screen.getByRole("alert")).toHaveTextContent("500");
  expect(screen.getByRole("button", { name: labels.download })).toBeDisabled();
  fireEvent.change(screen.getByLabelText(labels.exportReason), { target: { value: "" } });
  expect(screen.getByRole("alert")).toHaveTextContent("500");
  expect(screen.getByRole("button", { name: labels.download })).toBeDisabled();
});

it("keeps export locked after the completion response is lost", async () => {
  vi.mocked(operatorRequest)
    .mockResolvedValueOnce([])
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockRejectedValueOnce(new Error("Connection dropped"));
  vi.mocked(requestPasskeyAssertion).mockResolvedValueOnce({} as Awaited<ReturnType<typeof requestPasskeyAssertion>>);
  render(<OperatorAudit locale="ko" operatorID="operator-fixture" labels={labels} canExport />);
  await screen.findByText(labels.empty);
  fireEvent.change(screen.getByRole("textbox", { name: labels.exportReason }), { target: { value: "Incident review" } });
  const button = screen.getByRole("button", { name: labels.download });
  fireEvent.click(button);
  expect(await screen.findByText(labels.exportStatus.unconfirmed)).toBeInTheDocument();
  expect(button).toBeDisabled();
  fireEvent.click(button);
  expect(operatorRequest).toHaveBeenCalledTimes(3);
});

it("downloads a JSON result only after user-verified export succeeds", async () => {
  const operationID = "17777eea-214d-49d9-8c6c-3696f0568ad2";
  vi.mocked(operatorRequest)
    .mockResolvedValueOnce([])
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockResolvedValueOnce({ auditExport: [], operationID });
  vi.mocked(requestPasskeyAssertion).mockResolvedValueOnce({} as Awaited<ReturnType<typeof requestPasskeyAssertion>>);
  const createURL = vi.fn(() => "blob:fixture");
  vi.stubGlobal("URL", Object.assign(class extends URL {}, { createObjectURL: createURL, revokeObjectURL: vi.fn() }));
  let filename: string | undefined;
  const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(function (this: HTMLAnchorElement) {
    filename = this.download;
  });
  try {
    render(<OperatorAudit locale="ko" operatorID="superadmin-fixture" labels={labels} canExport />);
    await screen.findByText(labels.empty);
    fireEvent.change(screen.getByRole("textbox", { name: labels.exportReason }), { target: { value: "Incident review" } });
    expect(createURL).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: labels.download }));
    await waitFor(() => expect(screen.getByLabelText(labels.exportReason)).toHaveValue(""));
    expect(filename).toBe(`operator-audit-${operationID}.json`);
    const receipt = screen.getByRole("status");
    expect(receipt).toHaveTextContent(operationID);
    expect(receipt).toHaveTextContent("감사 담당자");
    expect(receipt).not.toHaveTextContent("Incident review");
    fireEvent.change(screen.getByLabelText(labels.exportReason), { target: { value: "New review" } });
    expect(screen.queryByText(operationID)).not.toBeInTheDocument();
    expect(createURL).toHaveBeenCalledTimes(1);
    expect(operatorRequest).toHaveBeenCalledWith("ko", "/api/operator/auth/action", "POST",
      expect.objectContaining({ action: { kind: "exportAudit", reason: "Incident review" } }),
      expect.objectContaining({ expectedOperatorID: "superadmin-fixture" }));
  } finally {
    click.mockRestore();
    vi.unstubAllGlobals();
  }
});

it("never reports a completed export for a malformed operation ID", async () => {
  vi.mocked(operatorRequest)
    .mockResolvedValueOnce([])
    .mockResolvedValueOnce({ userVerification: "required" })
    .mockResolvedValueOnce({ auditExport: [], operationID: "-".repeat(36) });
  vi.mocked(requestPasskeyAssertion).mockResolvedValueOnce({} as Awaited<ReturnType<typeof requestPasskeyAssertion>>);
  const createURL = vi.fn(() => "blob:invalid");
  vi.stubGlobal("URL", Object.assign(class extends URL {}, { createObjectURL: createURL, revokeObjectURL: vi.fn() }));
  const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => {});
  try {
    render(<OperatorAudit locale="ko" operatorID="superadmin-fixture" labels={labels} canExport />);
    await screen.findByText(labels.empty);
    fireEvent.change(screen.getByLabelText(labels.exportReason), { target: { value: "Incident review" } });
    fireEvent.click(screen.getByRole("button", { name: labels.download }));
    expect(await screen.findByRole("alert")).toHaveTextContent(labels.exportStatus.unconfirmed);
    expect(createURL).not.toHaveBeenCalled();
    expect(click).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: labels.download })).toBeDisabled();
  } finally {
    click.mockRestore();
    vi.unstubAllGlobals();
  }
});
