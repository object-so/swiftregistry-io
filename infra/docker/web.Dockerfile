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
ARG NEXT_PUBLIC_DEFAULT_LOCALE=ko
ENV NEXT_PUBLIC_DEFAULT_LOCALE=$NEXT_PUBLIC_DEFAULT_LOCALE
RUN pnpm run build

FROM node:20-slim AS runtime
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
ENV NODE_ENV=production
RUN corepack enable
WORKDIR /app
COPY --from=build /app/package.json /app/pnpm-lock.yaml ./
COPY --from=build /app/node_modules ./node_modules
COPY --from=build /app/.next ./.next
COPY --from=build /app/next.config.ts ./next.config.ts
USER node
EXPOSE 3000
CMD ["pnpm", "run", "start"]
