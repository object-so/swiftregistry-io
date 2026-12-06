import { render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { proPrice } from "@/lib/pricing";
import { publicHref } from "@/lib/urls";
import { BillingCheckout } from "./BillingCheckout";

it.each(locales)("shows the shared Pro price and working refund URL in %s", locale => {
  const t = getDictionary(locale).billing;
  render(<BillingCheckout locale={locale} orgId="test-org" />);
  expect(screen.getByText(proPrice(t.monthlyPrice))).toHaveTextContent("9,900");
  expect(screen.getByRole("link", { name: t.refundPolicy })).toHaveAttribute("href", publicHref(`/${locale}/legal/refund`));
});

it("states measured transfer terms only when the billing snapshot confirms the cutover", () => {
  render(<BillingCheckout locale="en" orgId="fixture-org" transferBasis="measured" />);
  expect(screen.getByText(/Transfer is measured by response body bytes sent/)).toBeInTheDocument();
  expect(screen.queryByText(/download link issuance basis/)).not.toBeInTheDocument();
});
