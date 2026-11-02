import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  // 프로덕션 이미지에서 devDependencies를 배제하기 위해 Next standalone 산출물을 만든다(#201):
  // .next/standalone 에 추적된 prod 런타임(server.js + 최소 node_modules)만 포함되므로
  // Dockerfile runtime 스테이지가 그것만 복사한다(전체 node_modules 미동봉).
  output: "standalone",

  async headers() {
    return [{
      source: "/:locale(ko|en|ja)/:recovery(forgot-password|reset-password|verify-email)",
      headers: [
        { key: "Referrer-Policy", value: "no-referrer" },
        { key: "Cache-Control", value: "no-store" },
      ],
    }];
  },

  // 브라우저가 `/api/*`를 API 서버(NEXT_PUBLIC_APP_BASE_URL과 별도 오리진일 수 있는 API_INTERNAL_URL)로
  // same-origin처럼 호출하게 하는 프록시(#222). CORS 미들웨어를 서버에 추가하지 않아도 되고,
  // `credentials:"include"`가 그대로 동작한다 — 주의: 이 rewrite는 **브라우저 fetch에만** 적용된다.
  // 서버 컴포넌트 자신의 fetch(dashboard 인증 가드 등)는 이 설정을 거치지 않으므로 그쪽은 별도로
  // API_INTERNAL_URL을 직접 호출해야 한다(web/lib/auth/session.ts).
  async rewrites() {
    const apiInternalUrl = process.env.API_INTERNAL_URL;
    if (!apiInternalUrl) return [];
    // middleware.ts는 대시보드/로그인 등 앱 세그먼트를 app 호스트(NEXT_PUBLIC_APP_BASE_URL)로만
    // 게이팅하는데, 이 rewrite는 host 조건이 없으면 모든 호스트(공개 마케팅 호스트 포함)에서
    // /api/*가 그대로 프록시돼 세션 쿠키 발급·조직/토큰 관리 API가 마케팅 표면에 노출된다(#222
    // Codex 지적). app 호스트가 설정된 경우 그 호스트에서 온 요청으로 제한한다 — 단일 호스트 개발
    // (NEXT_PUBLIC_APP_BASE_URL 미설정)에서는 호스트 분리 자체가 없으므로 제한하지 않는다.
    // matchHas()가 req.headers.host에서 포트를 잘라내고 hostname만 비교하므로(Next.js 내부
    // 구현, prepare-destination.js) has.value에는 포트 없는 hostname만 써야 한다 — 포트를
    // 포함하면(.host) 매칭이 항상 실패한다. 매칭은 `new RegExp(`^${value}$`)`로 이미 자동
    // 앵커링되므로 직접 ^...$를 추가할 필요도 없다.
    let appHostname: string | undefined;
    try {
      appHostname = process.env.NEXT_PUBLIC_APP_BASE_URL
        ? new URL(process.env.NEXT_PUBLIC_APP_BASE_URL).hostname
        : undefined;
    } catch {
      appHostname = undefined;
    }
    // app 호스트가 없으면(미설정 또는 파싱 실패) middleware.ts와 동일하게 fail-closed한다 —
    // 명시적 단일 호스트 개발(ALLOW_SINGLE_HOST_DEV=true) opt-in에서만 게이팅 없이 프록시를
    // 허용한다. 그렇지 않으면 설정 실수로 NEXT_PUBLIC_APP_BASE_URL이 빠졌을 때 middleware는
    // 앱 세그먼트를 막아도 이 rewrite는 fail-open으로 모든 호스트에 열려 비일관적이었다(#222
    // Codex 지적).
    if (!appHostname && process.env.ALLOW_SINGLE_HOST_DEV !== "true") return [];
    return [
      {
        source: "/api/:path*",
        destination: `${apiInternalUrl.replace(/\/+$/, "")}/api/:path*`,
        ...(appHostname
          ? { has: [{ type: "host" as const, value: appHostname.replace(/\./g, "\\.") }] }
          : {}),
      },
    ];
  },
};

export default nextConfig;
