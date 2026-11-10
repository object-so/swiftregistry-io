import { fireEvent, render } from "@testing-library/react";
import { expect, it } from "vitest";
import { useOrganizationDraft } from "./OrganizationDraft";
function Draft({ active }: { active: boolean }) { useOrganizationDraft(active); return null; }
it("P2-D-UNLOAD protects standalone forms only while a draft exists and removes its listener", () => {
  const { rerender, unmount } = render(<Draft active />);
  const blocked = new Event("beforeunload", { cancelable: true });
  fireEvent(window, blocked); expect(blocked.defaultPrevented).toBe(true);
  rerender(<Draft active={false} />);
  const allowed = new Event("beforeunload", { cancelable: true });
  fireEvent(window, allowed); expect(allowed.defaultPrevented).toBe(false);
  rerender(<Draft active />); unmount();
  const cleaned = new Event("beforeunload", { cancelable: true });
  fireEvent(window, cleaned); expect(cleaned.defaultPrevented).toBe(false);
});
