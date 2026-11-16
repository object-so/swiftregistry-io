import type { AccountIntent } from "./account-proofs";

const key = "swr-account-intent";
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
type Pending = { intent: AccountIntent; userID: string; origin: string; expiresAt: number };

function read(value: unknown, userID: string, origin: string, now: number): Pending | null {
  if (!value || typeof value !== "object") return null;
  const pending = value as Partial<Pending>, intent = pending.intent;
  if (typeof pending.userID !== "string" || !uuid.test(pending.userID) || !uuid.test(userID) ||
      pending.userID.toLowerCase() !== userID.toLowerCase() || pending.origin !== origin ||
      typeof pending.expiresAt !== "number" || !Number.isFinite(pending.expiresAt) || !Number.isFinite(now) ||
      pending.expiresAt <= now || pending.expiresAt > now + 300_000 || !intent ||
      typeof intent.id !== "string" || !uuid.test(intent.id) || !["ko", "en", "ja"].includes(intent.locale)) return null;
  switch (intent.kind) {
    case "link": if (intent.target !== "github" && intent.target !== "google") return null; break;
    case "unlink": case "removePasskey": if (typeof intent.target !== "string" || !uuid.test(intent.target)) return null; break;
    case "setPassword": case "removePassword": case "registerPasskey": if (intent.target != null) return null; break;
    default: return null;
  }
  // Copy only public intent fields, even if storage was modified by an older client.
  return { userID: userID.toLowerCase(), origin, expiresAt: pending.expiresAt,
    intent: { id: intent.id.toLowerCase(), kind: intent.kind, target: intent.target ?? null, locale: intent.locale } as AccountIntent };
}

export function saveAccountIntent(storage: Storage, intent: AccountIntent, userID: string, origin: string, expiresAt: string, now = Date.now()) {
  const pending = read({ intent, userID, origin, expiresAt: Date.parse(expiresAt) }, userID, origin, now);
  if (!pending) throw new Error("Invalid pending account intent");
  storage.setItem(key, JSON.stringify(pending));
}

/** A redirect resumes the confirmation panel; it never executes the pending mutation. */
export function resumeAccountIntent(storage: Storage, intentID: string, userID: string, origin: string, now = Date.now()): AccountIntent | null {
  const raw = storage.getItem(key);
  storage.removeItem(key);
  if (!raw || raw.length > 2048) return null;
  try {
    const pending = read(JSON.parse(raw), userID, origin, now);
    return uuid.test(intentID) && pending?.intent.id === intentID.toLowerCase() ? pending.intent : null;
  } catch { return null; }
}

export function clearAccountIntent(storage: Storage) { storage.removeItem(key); }
