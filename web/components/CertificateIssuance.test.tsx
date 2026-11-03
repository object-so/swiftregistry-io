import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { getDictionary } from "@/lib/i18n";
import { CertificateIssuance } from "./CertificateIssuance";
const { request } = vi.hoisted(() => ({ request: vi.fn() }));
vi.mock("@/lib/api/dashboard-signing", () => ({ dashboardRequest: request }));
afterEach(() => { cleanup(); vi.clearAllMocks(); });
describe("CSR issuance", () => {
  it("blocks private key content and does not implicitly approve CA trust", async () => {
    request.mockResolvedValue({});
    const t = getDictionary("en").signingUI, refresh = vi.fn().mockResolvedValue(undefined);
    render(<CertificateIssuance orgID="org1" locale="en" t={t} refresh={refresh} />);
    const input = screen.getByLabelText(t.csrPEM), submit = screen.getByRole("button", { name: t.csrSubmit });
    fireEvent.change(input, { target: { value: "-----BEGIN CERTIFICATE REQUEST-----\n-----BEGIN PRIVATE KEY-----" } });
    expect(submit).toBeDisabled(); expect(request).not.toHaveBeenCalled();
    const pem = "-----BEGIN CERTIFICATE REQUEST-----\nCSR\n-----END CERTIFICATE REQUEST-----";
    fireEvent.change(input, { target: { value: pem } }); fireEvent.click(submit);
    await waitFor(() => expect(refresh).toHaveBeenCalledOnce());
    expect(request).toHaveBeenCalledWith("en", "/api/orgs/org1/signing/csr", { csrPEM: pem });
    expect(request).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("status")).toHaveTextContent(t.csrPending);
  });
});
