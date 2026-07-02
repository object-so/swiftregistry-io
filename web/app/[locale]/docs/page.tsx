import { redirect } from "next/navigation";

/// 문서 허브가 생기기 전까지 /docs 는 유일한 문서인 quickstart로 보낸다(잘린 URL 404 방지).
export default async function DocsIndex({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  redirect(`/${locale}/docs/quickstart`);
}
