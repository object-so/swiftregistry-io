import NotFoundContent from "@/components/NotFoundContent";

// notFound()가 [locale] 세그먼트에서 호출될 때(예: 없는 패키지) 셸(헤더/푸터) 안에서 렌더된다.
// 로케일 판별은 NotFoundContent가 usePathname으로 처리한다.
export default function NotFound() {
  return <NotFoundContent />;
}
