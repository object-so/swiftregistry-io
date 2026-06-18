import { NextResponse } from "next/server";

/// 웹 앱 liveness. 컨테이너 헬스체크/로드밸런서용.
export function GET() {
  return NextResponse.json({ status: "ok" });
}
