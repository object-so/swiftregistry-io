import { notFound } from "next/navigation";

// 일치하는 경로가 없는 주소도 Next.js 기본 404가 아니라 공개 셸의 언어별 404를 쓰게 한다.
export default function UnmatchedPath() {
  notFound();
}
