import { test, expect } from "@playwright/test";
for (const width of [1280, 390]) {
test(`authenticated signer approval and release lifecycle (${width}px)`, async ({ page }) => {
  await page.setViewportSize({ width, height: 844 });
  let requestStatus = "pending";
  let isYanked = false;
  await page.goto("/ko/login");
  await page.getByLabel("이메일").fill("signing@example.com");
  await page.getByLabel("비밀번호").fill("hunter2-secret");
  await page.getByRole("button", { name: "로그인", exact: true }).click();
  await expect(page).toHaveURL(url => url.pathname === "/ko/dashboard" && url.searchParams.get("org") === "00000000-0000-0000-0000-0000000000a1");
  await page.route("**/api/orgs/*/signing/certificates", (route) =>
    route.fulfill({
      json: [
        {
          id: "c1",
          organizationID: "00000000-0000-0000-0000-0000000000a1",
          subject: "Acme signing",
          issuer: "Acme CA",
          fingerprint: "cert-sha256",
          publicKeyFingerprint: "key-sha256",
          notBefore: "2026-01-01",
          notAfter: "2027-01-01",
          status: "active",
          kind: "publisherSignature",
          pem: "",
          decision: "valid",
          diagnostic: { severity: "OK", title: "Valid" },
        },
      ],
    }),
  );
  await page.route("**/api/orgs/*/signing/trust-roots", (route) => route.fulfill({ json: [] }));
  await page.route("**/api/orgs/*/signing/certificate-requests", route => route.fulfill({ json: [{
    id: "request1", certificateID: "c1", fingerprint: "cert-sha256", publicKeyFingerprint: "key-sha256",
    status: requestStatus, certificateStatus: requestStatus === "approved" ? "active" : "blocked",
    createdAt: "2026-10-27T00:00:00Z", decidedAt: requestStatus === "pending" ? null : "2026-10-27T01:00:00Z",
  }] }));
  await page.route("**/api/orgs/*/signing/certificate-requests/request1/decision", async route => {
    expect(route.request().method()).toBe("POST");
    expect(route.request().headers()["x-csrf-token"]).toBeTruthy();
    expect(route.request().postDataJSON()).toEqual({ decision: "approve" });
    requestStatus = "approved";
    await route.fulfill({ json: {} });
  });
  await page.route("**/api/orgs/*/packages/acme/kit/releases/1.0.0", async route => {
    if (route.request().method() === "PATCH") {
      expect(route.request().headers()["x-csrf-token"]).toBeTruthy();
      isYanked = route.request().postDataJSON().isYanked;
    }
    await route.fulfill({ json: { scope: "acme", name: "kit", version: "1.0.0", isYanked } });
  });
  await page.goto("/ko/dashboard/signing/certificates");
  await expect(page.getByRole("heading", { name: "서명 인증서", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Acme signing" })).toBeVisible();
  await expect(page.getByText("지문 (SHA-256): cert-sha256")).toBeVisible();
  await page.getByRole("button", { name: "승인: cert-sha256", exact: true }).click();
  await expect(page.getByRole("button", { name: "승인: cert-sha256", exact: true })).toBeDisabled();
  await expect(page.getByText("승인됨", { exact: true })).toBeVisible();
  await page.goto("/ko/dashboard/signing");
  await expect(page.getByRole("heading", { name: "패키지 서명 정책" })).toBeVisible();
  await page.getByLabel("릴리스 scope", { exact: true }).fill("acme");
  await page.getByLabel("릴리스 패키지", { exact: true }).fill("kit");
  await page.getByLabel("릴리스 버전", { exact: true }).fill("1.0.0");
  await page.getByRole("button", { name: "릴리스 조회", exact: true }).click();
  await page.getByRole("button", { name: "릴리스 철회", exact: true }).click();
  await expect(page.getByText("철회됨", { exact: true })).toBeVisible();
  await page.getByRole("button", { name: "릴리스 복원", exact: true }).click();
  await expect(page.getByText("사용 가능", { exact: true })).toBeVisible();
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});

}
