import { redirect } from "next/navigation";

/// 통합 문서 허브가 생기기 전까지 /docs 는 개념 소개 문서(basics)로 보낸다(잘린 URL 404 방지).
/// basics → quickstart → migration → xcode 로 이어진다.
export default async function DocsIndex({
  params,
}: {
  params: Promise<{ locale: string }>;
}) {
  const { locale } = await params;
  redirect(`/${locale}/docs/basics`);
}
