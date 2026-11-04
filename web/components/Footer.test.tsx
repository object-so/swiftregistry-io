import { render, screen } from "@testing-library/react";
import { expect, it } from "vitest";
import { getDictionary, locales } from "@/lib/i18n";
import { Footer } from "./Footer";

it.each(locales)("renders localized legal links and merchant information in %s", locale => {
  const dict = getDictionary(locale);
  render(<Footer dict={dict} locale={locale} />);
  for (const doc of ["terms", "privacy", "refund"] as const) {
    expect(screen.getByRole("link", { name: dict.legal[doc] })).toHaveAttribute("href", `/${locale}/legal/${doc}`);
  }
  expect(screen.getByText(dict.footer.merchant)).toBeInTheDocument();
  expect(screen.getByText(dict.footer.registration)).toHaveTextContent("113-59-00420");
  expect(screen.getByText(dict.footer.address)).toBeInTheDocument();
  expect(screen.getByRole("link", { name: "contact@object.so" })).toHaveAttribute("href", "mailto:contact@object.so");
});
