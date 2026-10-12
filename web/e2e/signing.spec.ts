import { test, expect } from "@playwright/test";
test("authenticated signing certificate list", async ({ page }) => {
  await page.goto("/ko/login");
  await page.getByLabel("이메일").fill("signing@example.com");
  await page.getByLabel("비밀번호").fill("hunter2-secret");
  await page.getByRole("button", { name: "로그인", exact: true }).click();
  await expect(page).toHaveURL(/\/ko\/dashboard$/);
  await page.route("**/api/orgs/*/signing/certificates", (route) =>
    route.fulfill({
      json: [
        {
          id: "c1",
          organizationID: "o1",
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
  await page.goto("/ko/dashboard/signing/certificates");
  await expect(page.getByRole("heading", { name: "서명 인증서", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Acme signing" })).toBeVisible();
  await expect(page.getByText("지문 (SHA-256): cert-sha256")).toBeVisible();
  await page.goto("/ko/dashboard/signing");
  await expect(page.getByRole("heading", { name: "패키지 서명 정책" })).toBeVisible();
});
