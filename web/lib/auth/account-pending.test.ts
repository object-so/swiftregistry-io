import { describe, expect, it } from "vitest";
import { clearAccountIntent, resumeAccountIntent, saveAccountIntent } from "./account-pending";

const userID = "00000000-0000-4000-8000-000000000001", origin = "https://console.fixture.invalid", now = 1_900_000_000_000;
const intent = { id: "00000000-0000-4000-8000-000000000002", kind: "registerPasskey", locale: "ko" } as const;
const expires = new Date(now + 300_000).toISOString();
function storage() {
  const values = new Map<string, string>();
  return { getItem: (key: string) => values.get(key) ?? null, setItem: (key: string, value: string) => { values.set(key, value); }, removeItem: (key: string) => { values.delete(key); },
    clear: () => values.clear(), key: (index: number) => [...values.keys()][index] ?? null, get length() { return values.size; } } satisfies Storage;
}

describe("pending account redirect intent", () => {
  it("stores only public metadata and resumes once, without executing anything", () => {
    const store = storage();
    saveAccountIntent(store, { ...intent, password: "never-store", proof: "never-store" } as typeof intent, userID, origin, expires, now);
    expect(store.getItem(store.key(0)!)).not.toContain("never-store");
    expect(resumeAccountIntent(store, intent.id, userID, origin, now)).toEqual({ ...intent, target: null });
    expect(resumeAccountIntent(store, intent.id, userID, origin, now)).toBeNull();
  });

  it.each(["user", "origin", "intent", "expired"])("discards a %s mismatch", mismatch => {
    const store = storage(); saveAccountIntent(store, intent, userID, origin, expires, now);
    expect(resumeAccountIntent(store, mismatch === "intent" ? userID : intent.id,
      mismatch === "user" ? intent.id : userID, mismatch === "origin" ? "https://app.fixture.invalid" : origin,
      mismatch === "expired" ? now + 300_000 : now)).toBeNull();
    expect(store.length).toBe(0);
  });

  it("rejects malformed, oversized and future entries and clears cancellation", () => {
    const store = storage();
    for (const raw of ["{", "x".repeat(2049), JSON.stringify({ intent, userID, origin, expiresAt: now + 300_001 })]) {
      store.setItem("swr-account-intent", raw);
      expect(resumeAccountIntent(store, intent.id, userID, origin, now)).toBeNull(); expect(store.length).toBe(0);
    }
    expect(() => saveAccountIntent(store, intent, userID, origin, "invalid", now)).toThrow();
    saveAccountIntent(store, intent, userID, origin, expires, now); clearAccountIntent(store); expect(store.length).toBe(0);
  });

  it("resumes the same UUID account and intent across server/browser letter casing", () => {
    const store = storage(), id = "abcdefab-abcd-4abc-8abc-abcdefabcdef", account = "fedcbafe-dcba-4cba-8cba-fedcbafedcba";
    saveAccountIntent(store, { ...intent, id }, account, origin, expires, now);
    expect(resumeAccountIntent(store, id.toUpperCase(), account.toUpperCase(), origin, now)).toEqual({ ...intent, id, target: null });
  });
});
