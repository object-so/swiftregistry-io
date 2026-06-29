# syntax=docker/dockerfile:1
# Next.js 웹 프로덕션 빌드. build.context 는 저장소 루트.
# packageManager(pnpm@9.15.4)는 corepack이 자동 사용한다.

FROM node:20-slim AS build
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
RUN corepack enable
WORKDIR /app
COPY web/package.json web/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY web/ ./
# NEXT_PUBLIC_* 는 빌드 시점에 클라이언트 번들로 인라인된다 → build arg로 받아 빌드에 반영.
# 특히 호스트 분리상 auth/대시보드 링크(appHref)는 APP_BASE_URL을 빌드에 주입해야 공개 오리진으로 새지 않는다.
ARG NEXT_PUBLIC_DEFAULT_LOCALE=ko
ARG NEXT_PUBLIC_APP_BASE_URL=
ARG NEXT_PUBLIC_PUBLIC_BASE_URL=
ARG NEXT_PUBLIC_REGISTRY_BASE_URL=
ENV NEXT_PUBLIC_DEFAULT_LOCALE=$NEXT_PUBLIC_DEFAULT_LOCALE
ENV NEXT_PUBLIC_APP_BASE_URL=$NEXT_PUBLIC_APP_BASE_URL
ENV NEXT_PUBLIC_PUBLIC_BASE_URL=$NEXT_PUBLIC_PUBLIC_BASE_URL
ENV NEXT_PUBLIC_REGISTRY_BASE_URL=$NEXT_PUBLIC_REGISTRY_BASE_URL
RUN pnpm run build

FROM node:20-slim AS runtime
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
ENV NODE_ENV=production
RUN corepack enable
WORKDIR /app
COPY --from=build /app/package.json /app/pnpm-lock.yaml ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/.next ./.next
# self-host 폰트 등 정적 자산(/fonts/*.woff2)은 런타임에 public/ 에서 서빙된다 → 런타임 이미지에 복사.
COPY --from=build /app/public ./public
COPY --from=build /app/next.config.ts ./next.config.ts
USER node
EXPOSE 3000
CMD ["pnpm", "run", "start"]
