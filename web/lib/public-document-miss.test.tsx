import { expect, it, vi } from "vitest";
import { publicDocumentMiss } from "./public-document-miss";
import { PublicDocumentMiss } from "@/components/PublicDocumentMiss";

vi.mock("next/navigation", () => ({ notFound: () => { throw Error("NEXT_NOT_FOUND"); } }));

it.each(["ko", "en", "ja"])("selects no-script HTML only for document requests in %s", locale => {
  const element = publicDocumentMiss(locale, new Headers({ accept: "text/html,application/xhtml+xml" }));
  expect(element.type).toBe(PublicDocumentMiss);
  expect(element.props.locale).toBe(locale);
});

it.each(["rsc", "next-router-state-tree", "next-router-prefetch", "next-action"])("keeps %s on the original error path", key => {
  expect(() => publicDocumentMiss("en", new Headers({ accept: "text/html", [key]: "1" }))).toThrow("NEXT_NOT_FOUND");
});
it("does not turn Flight or JSON into a document", () => {
  for (const accept of ["*/*", "text/x-component", "application/json"]) {
    expect(() => publicDocumentMiss("ja", new Headers({ accept }))).toThrow("NEXT_NOT_FOUND");
  }
});
