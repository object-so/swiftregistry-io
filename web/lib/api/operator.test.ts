import { afterEach, describe, expect, it, vi } from "vitest";
import { operatorRequest, type OperatorPath } from "./operator";

const token = "fixture-nonce-012345678901234567890123456789." + "a".repeat(64);
const actor = "abcdefab-abcd-4abc-8abc-abcdefabcdef";
const json = (value: unknown, status = 200) => new Response(JSON.stringify(value), { status, headers: { "Content-Type": "application/json" } });

describe("operator request boundary", () => {
  afterEach(() => vi.unstubAllGlobals());

  it("uses only same-origin operator CSRF and retains its cancellation signal", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(json({ token })).mockResolvedValueOnce(new Response(null, { status: 204 }));
    vi.stubGlobal("fetch", fetch);
    const controller = new AbortController();
    await operatorRequest("ja", "/api/operator/auth/logout", "POST", undefined, { signal: controller.signal, expectedOperatorID: actor });
    expect(fetch.mock.calls.map(call => call[0])).toEqual(["/api/operator/auth/csrf", "/api/operator/auth/logout"]);
    for (const [, options] of fetch.mock.calls) expect(options).toMatchObject({ credentials: "same-origin", cache: "no-store", redirect: "error", signal: controller.signal });
    expect(fetch.mock.calls[1][1].headers).toMatchObject({ "X-Operator-Account-ID": actor, "X-CSRF-Token": token, "Accept-Language": "ja" });
    expect(fetch.mock.calls[1][1].headers).not.toHaveProperty("X-Account-User-ID");
  });

  it("rejects customer, external, traversal and unknown paths before any fetch", async () => {
    const fetch = vi.fn(); vi.stubGlobal("fetch", fetch);
    for (const path of ["/api/auth/login", "https://example.test/api/operator/auth/me", "//example.test/api/operator/auth/me",
      "/api/operator/auth/../account", "/api/operator/auth/me?next=other", "/api/operator/auth/unknown"]) {
      await expect(operatorRequest("ko", path as OperatorPath)).rejects.toThrow("Invalid operator request");
    }
    await expect(operatorRequest("ko", "/api/operator/auth/me", "POST")).rejects.toThrow("Invalid operator request");
    expect(fetch).not.toHaveBeenCalled();
  });

  it("reads a trusted publisher by exact UUID on the operator origin", async () => {
    const path = "/api/operator/auth/trusted-publishers/{registrationID}";
    const registrationID = "00000000-0000-4000-8000-000000000001";
    const fetch = vi.fn().mockResolvedValue(json({ id: registrationID }));
    vi.stubGlobal("fetch", fetch);
    for (const invalid of [undefined, registrationID + "\n", "../me", registrationID + "?id=other"]) {
      await expect(operatorRequest("ko", path, "GET", undefined, { registrationID: invalid })).rejects.toThrow("Invalid trusted publisher registration");
    }
    await expect(operatorRequest("ko", "/api/operator/auth/me", "GET", undefined, { registrationID })).rejects.toThrow("Invalid trusted publisher request");
    expect(fetch).not.toHaveBeenCalled();
    await expect(operatorRequest("ko", path, "GET", undefined, { registrationID, expectedOperatorID: actor })).resolves.toEqual({ id: registrationID });
    expect(fetch).toHaveBeenCalledExactlyOnceWith("/api/operator/auth/trusted-publishers/" + registrationID, {
      method: "GET", credentials: "same-origin", cache: "no-store", redirect: "error",
      headers: { "Accept-Language": "ko", "X-Operator-Account-ID": actor },
    });
  });

  it("uses only an exact candidate UUID for operator exception review", async () => {
    const path = "/api/operator/auth/supply-chain/candidates/{candidateID}";
    const candidateID = "00000000-0000-4000-8000-000000000004";
    const fetch = vi.fn().mockResolvedValue(json({ candidate: { candidateID } }));
    vi.stubGlobal("fetch", fetch);
    await expect(operatorRequest("en", path, "GET", undefined, { candidateID: candidateID + "/..", expectedOperatorID: actor }))
      .rejects.toThrow("Invalid supply chain candidate");
    await expect(operatorRequest("en", "/api/operator/auth/me", "GET", undefined, { candidateID }))
      .rejects.toThrow("Invalid supply chain candidate request");
    expect(fetch).not.toHaveBeenCalled();
    await expect(operatorRequest("en", path, "GET", undefined, { candidateID, expectedOperatorID: actor }))
      .resolves.toEqual({ candidate: { candidateID } });
    expect(fetch).toHaveBeenCalledExactlyOnceWith("/api/operator/auth/supply-chain/candidates/" + candidateID, {
      method: "GET", credentials: "same-origin", cache: "no-store", redirect: "error",
      headers: { "Accept-Language": "en", "X-Operator-Account-ID": actor },
    });
  });

  it("requires the displayed operator for protected writes and rejects misplaced or malformed IDs", async () => {
    const fetch = vi.fn(); vi.stubGlobal("fetch", fetch);
    for (const path of ["/api/operator/auth/logout", "/api/operator/auth/action/options", "/api/operator/auth/action"] as const) {
      await expect(operatorRequest("en", path, "POST", {})).rejects.toThrow("Missing operator context");
    }
    for (const id of ["", "invalid", actor + "," + actor, " " + actor]) {
      await expect(operatorRequest("en", "/api/operator/auth/logout", "POST", {}, { expectedOperatorID: id })).rejects.toThrow("Invalid operator context");
    }
    await expect(operatorRequest("en", "/api/operator/auth/passkey", "POST", {}, { expectedOperatorID: actor })).rejects.toThrow("Invalid operator context");
    expect(fetch).not.toHaveBeenCalled();
  });

  it("keeps the displayed subject and target despite mutable caller state changing during CSRF", async () => {
    const options = { expectedOperatorID: actor };
    const body = { kind: "invite", email: "intended@example.test", role: "support" };
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => {
      options.expectedOperatorID = "00000000-0000-4000-8000-000000000002";
      body.email = "changed@example.test"; body.role = "superadmin";
      return { token };
    } }).mockResolvedValueOnce(json({}));
    vi.stubGlobal("fetch", fetch);
    await operatorRequest("ko", "/api/operator/auth/action/options", "POST", body, options);
    expect(fetch.mock.calls[1][1].headers["X-Operator-Account-ID"]).toBe(actor);
    expect(JSON.parse(fetch.mock.calls[1][1].body)).toEqual({ kind: "invite", email: "intended@example.test", role: "support" });
  });

  it("does not write after cancellation during CSRF decoding", async () => {
    const controller = new AbortController();
    const fetch = vi.fn().mockResolvedValueOnce({ ok: true, json: async () => { controller.abort(); return { token }; } });
    vi.stubGlobal("fetch", fetch);
    await expect(operatorRequest("ko", "/api/operator/auth/logout", "POST", {}, { signal: controller.signal, expectedOperatorID: actor })).rejects.toMatchObject({ name: "AbortError" });
    expect(fetch).toHaveBeenCalledTimes(1);
  });

  it("does not fetch for an already cancelled operation", async () => {
    const fetch = vi.fn(); vi.stubGlobal("fetch", fetch);
    const controller = new AbortController(); controller.abort();
    await expect(operatorRequest("ko", "/api/operator/auth/me", "GET", undefined, { signal: controller.signal })).rejects.toMatchObject({ name: "AbortError" });
    expect(fetch).not.toHaveBeenCalled();
  });

  it("rejects invalid CSRF and stops on CSRF authentication failure", async () => {
    for (const response of [json({ token: "invalid" }), json({}, 401)]) {
      const fetch = vi.fn().mockResolvedValueOnce(response); vi.stubGlobal("fetch", fetch);
      await expect(operatorRequest("ko", "/api/operator/auth/logout", "POST", {}, { expectedOperatorID: actor })).rejects.toMatchObject({ status: response.status === 401 ? 401 : 503 });
      expect(fetch).toHaveBeenCalledTimes(1);
    }
  });

  it("surfaces a changed session without retrying the protected write", async () => {
    const fetch = vi.fn().mockResolvedValueOnce(json({ token })).mockResolvedValueOnce(json({ title: "Unauthorized" }, 401));
    vi.stubGlobal("fetch", fetch);
    await expect(operatorRequest("en", "/api/operator/auth/logout", "POST", {}, { expectedOperatorID: actor })).rejects.toMatchObject({ status: 401 });
    expect(fetch).toHaveBeenCalledTimes(2);
  });

  it("reads current identity without customer CSRF or an inferred displayed subject", async () => {
    const me = { account: { id: actor, name: "Operator", email: "operator@example.test", roles: ["support"] } };
    const fetch = vi.fn().mockResolvedValueOnce(json(me)); vi.stubGlobal("fetch", fetch);
    expect(await operatorRequest("en", "/api/operator/auth/me")).toEqual(me);
    expect(fetch).toHaveBeenCalledTimes(1);
    expect(fetch.mock.calls[0][1].headers).toEqual({ "Accept-Language": "en" });
  });
});
