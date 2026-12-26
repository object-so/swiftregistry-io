import { headers } from "next/headers";
import { publicDocumentMiss } from "@/lib/public-document-miss";

export default async function UnmatchedPath({ params }: { params: Promise<{ locale: string }> }) {
  return publicDocumentMiss((await params).locale, await headers());
}
