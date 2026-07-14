import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // 프로덕션 이미지에서 devDependencies를 배제하기 위해 Next standalone 산출물을 만든다(#201):
  // .next/standalone 에 추적된 prod 런타임(server.js + 최소 node_modules)만 포함되므로
  // Dockerfile runtime 스테이지가 그것만 복사한다(전체 node_modules 미동봉).
  output: "standalone",

  // 브라우저가 `/api/*`를 API 서버(NEXT_PUBLIC_APP_BASE_URL과 별도 오리진일 수 있는 API_INTERNAL_URL)로
  // same-origin처럼 호출하게 하는 프록시(#222). CORS 미들웨어를 서버에 추가하지 않아도 되고,
  // `credentials:"include"`가 그대로 동작한다 — 주의: 이 rewrite는 **브라우저 fetch에만** 적용된다.
  // 서버 컴포넌트 자신의 fetch(dashboard 인증 가드 등)는 이 설정을 거치지 않으므로 그쪽은 별도로
  // API_INTERNAL_URL을 직접 호출해야 한다(web/lib/auth/session.ts).
  async rewrites() {
    const apiInternalUrl = process.env.API_INTERNAL_URL;
    if (!apiInternalUrl) return [];
    return [
      { source: "/api/:path*", destination: `${apiInternalUrl.replace(/\/+$/, "")}/api/:path*` },
    ];
  },
};

export default nextConfig;
