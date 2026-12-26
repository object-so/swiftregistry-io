import { notFound } from "next/navigation";
import { PublicDocumentMiss } from "@/components/PublicDocumentMiss";
import { defaultLocale, isLocale } from "./i18n";

// HTML navigations need a body even with scripts disabled. For Flight,
// prefetches and actions keep Next's server-side notFound signal untouched.
export function publicDocumentMiss(locale: string, request: Pick<Headers, "get">) {
  // Next strips internal Flight headers from headers(). A Flight fetch can
  // therefore arrive here with only */*. Require an explicit HTML media type.
  const accept = request.get("accept") ?? "";
  if (!/(?:^|,)\s*text\/html(?:\s*[,;]|$)/i.test(accept) ||
      accept.includes("text/x-component") || request.get("rsc") || request.get("next-action") ||
      request.get("next-router-prefetch") || request.get("next-router-state-tree")) notFound();
  return <PublicDocumentMiss locale={isLocale(locale) ? locale : defaultLocale} />;
}
