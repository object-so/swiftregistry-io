import type { MetadataRoute } from "next";
import { PUBLIC_ORIGIN } from "@/lib/seo";

export default function robots(): MetadataRoute.Robots {
  // Crawling remains allowed so crawlers can read auth/console noindex metadata.
  return { rules: { userAgent: "*", allow: "/" }, sitemap: `${PUBLIC_ORIGIN}/sitemap.xml` };
}
