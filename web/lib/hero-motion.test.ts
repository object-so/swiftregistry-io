import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { HERO_MOTION_INIT } from "./hero-motion";

let query: EventTarget & { matches: boolean };
beforeEach(() => {
  vi.useFakeTimers();
  sessionStorage.clear();
  history.replaceState(null, "", "/ko");
  query = Object.assign(new EventTarget(), { matches: false });
  vi.stubGlobal("matchMedia", () => query);
});
afterEach(() => {
  document.dispatchEvent(new Event("visibilitychange"));
  document.documentElement.removeAttribute("data-hero-motion");
  vi.restoreAllMocks(); vi.useRealTimers(); vi.unstubAllGlobals();
});
const run = () => new Function(HERO_MOTION_INIT)();
it("finishes within 1.2 seconds and never repeats in this tab", () => {
  run(); expect(document.documentElement.dataset.heroMotion).toBe("intro");
  vi.advanceTimersByTime(1200);
  expect(document.documentElement.dataset.heroMotion).toBeUndefined();
  run(); expect(document.documentElement.dataset.heroMotion).toBeUndefined();
});
it.each(["pointerdown", "keydown"])("finishes immediately on %s without consuming input", type => {
  const cleared = vi.spyOn(globalThis, "clearTimeout"); run(); const event = new Event(type, { cancelable: true }); document.dispatchEvent(event);
  expect(document.documentElement.dataset.heroMotion).toBeUndefined();
  expect(event.defaultPrevented).toBe(false); expect(cleared).toHaveBeenCalledTimes(1);
});
it("honors initial and runtime reduced-motion preferences", () => {
  const cleared = vi.spyOn(globalThis, "clearTimeout");
  query.matches = true; run(); expect(document.documentElement.dataset.heroMotion).toBeUndefined();
  query.matches = false; run(); expect(document.documentElement.dataset.heroMotion).toBe("intro");
  query.matches = true; query.dispatchEvent(new Event("change"));
  expect(document.documentElement.dataset.heroMotion).toBeUndefined(); expect(cleared).toHaveBeenCalledTimes(1);
});
it("does not animate console or document pages", () => {
  history.replaceState(null, "", "/ko/docs"); run();
  expect(document.documentElement.dataset.heroMotion).toBeUndefined(); expect(sessionStorage.length).toBe(0);
});
it("leaves content static when matchMedia is unsupported", () => {
  vi.stubGlobal("matchMedia", undefined); run();
  expect(document.documentElement.dataset.heroMotion).toBeUndefined();
});
