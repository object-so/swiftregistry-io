import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // 프로덕션 이미지에서 devDependencies를 배제하기 위해 Next standalone 산출물을 만든다(#201):
  // .next/standalone 에 추적된 prod 런타임(server.js + 최소 node_modules)만 포함되므로
  // Dockerfile runtime 스테이지가 그것만 복사한다(전체 node_modules 미동봉).
  output: "standalone",
};

export default nextConfig;
