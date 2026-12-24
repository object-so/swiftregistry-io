// @vitest-environment node
import { expect, it } from "vitest";
import { GET } from "./route";

it("returns 200 with the web liveness payload", async () => {
  const response = GET();

  expect(response.status).toBe(200);
  expect(await response.json()).toEqual({ status: "ok" });
});
