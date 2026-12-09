# syntax=docker/dockerfile:1@sha256:4edf897a3ffa55b89f906fc8cc78afdb3f1834cc9c7083565e611a8a7d5fe99e
# Next.js 웹 프로덕션 빌드. build.context 는 저장소 루트.
# packageManager(pnpm@9.15.4)는 corepack이 자동 사용한다.

# 🔴 베이스도 다이제스트로 핀한다(위 server.Dockerfile 과 같은 이유).
# 새 24.x 보안 릴리스의 정확한 trixie-slim 태그와 imagetools inspect의 최상위 Digest를 함께 갱신한다.
# `docker manifest inspect -v` 는 플랫폼별 descriptor 를 보여줘 한 아키텍처에 고정된 다이제스트를
# 집게 만든다(이 저장소에서 실제로 그렇게 배포가 깨졌다).
FROM node:24.22.3-trixie-slim@sha256:4d00acb4bcc42c454c4eb801526f7ad7f772ea3bd4fd168c5cc2e384abcbb9d4 AS node-base

# shortcut: apply DSA-6693-1 here until the pinned distroless base carries the fixed libc6.
FROM node-base AS libc-patch
WORKDIR /tmp/libc-package
RUN apt-get update \
 && apt-get download libc6 \
 && set -- libc6_*.deb \
 && dpkg --compare-versions "$(dpkg-deb --field "$1" Version)" ge 2.41-12+deb13u6 \
 && dpkg-deb --extract "$1" /libc-runtime \
 && dpkg-deb --control "$1" /tmp/libc-control \
 && install -Dm644 /tmp/libc-control/control /libc-runtime/var/lib/dpkg/status.d/libc6 \
 && install -Dm644 /tmp/libc-control/md5sums /libc-runtime/var/lib/dpkg/status.d/libc6.md5sums

FROM node-base AS build
ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0
RUN corepack enable
WORKDIR /app
COPY web/package.json web/pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile
COPY web/ ./
# NEXT_PUBLIC_* 는 빌드 시점에 클라이언트 번들로 인라인된다 → build arg로 받아 빌드에 반영.
# 특히 호스트 분리상 auth/대시보드 링크(appHref)는 APP_BASE_URL을 빌드에 주입해야 공개 오리진으로 새지 않는다.
# 클라이언트 키를 바꾸면 웹 이미지를 다시 빌드해야 한다.
ARG NEXT_PUBLIC_TOSS_CLIENT_KEY=
ENV NEXT_PUBLIC_TOSS_CLIENT_KEY=$NEXT_PUBLIC_TOSS_CLIENT_KEY
ARG NEXT_PUBLIC_DEFAULT_LOCALE=ko
ARG NEXT_PUBLIC_APP_BASE_URL=
ARG NEXT_PUBLIC_LEGACY_APP_ORIGIN=
ARG NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL=
ARG NEXT_PUBLIC_PUBLIC_BASE_URL=
ARG NEXT_PUBLIC_REGISTRY_BASE_URL=
ENV NEXT_PUBLIC_DEFAULT_LOCALE=$NEXT_PUBLIC_DEFAULT_LOCALE
ENV NEXT_PUBLIC_APP_BASE_URL=$NEXT_PUBLIC_APP_BASE_URL
ENV NEXT_PUBLIC_LEGACY_APP_ORIGIN=$NEXT_PUBLIC_LEGACY_APP_ORIGIN
ENV NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL=$NEXT_PUBLIC_LEGACY_APP_ORIGIN_UNTIL
ENV NEXT_PUBLIC_PUBLIC_BASE_URL=$NEXT_PUBLIC_PUBLIC_BASE_URL
ENV NEXT_PUBLIC_REGISTRY_BASE_URL=$NEXT_PUBLIC_REGISTRY_BASE_URL
# NEXT_PUBLIC_* 는 아니지만 next.config.ts의 rewrites()가 빌드 시점(next build)에 평가되어
# 결과가 고정되므로, /api/* 프록시가 동작하려면 이 값도 빌드에 필요하다(런타임 env로는 늦음,
# #222 Codex 지적). session.ts 등 런타임 fetch는 별도로 컨테이너 environment의 값을 읽는다.
# rewrites()는 NEXT_PUBLIC_APP_BASE_URL의 host로 프록시를 게이팅하고, 그 값이 없으면
# ALLOW_SINGLE_HOST_DEV=true일 때만 게이팅 없이 연다(fail-closed, #222 Codex 지적) — 둘 다
# 빌드 타임 값이 필요하다.
ARG API_INTERNAL_URL=
ARG ALLOW_SINGLE_HOST_DEV=
ENV API_INTERNAL_URL=$API_INTERNAL_URL
ENV ALLOW_SINGLE_HOST_DEV=$ALLOW_SINGLE_HOST_DEV
# 빈 값이면 이미지는 여전히 "빌드"는 되지만 /api/* 프록시가 없는 죽은 로그인/로그아웃으로 조용히
# 구워진다 — CI의 docker-build 검증이 이를 못 잡았다(#222 Codex 지적). 필수 값 누락을 빌드
# 실패로 드러낸다.
RUN test -n "$API_INTERNAL_URL" || { echo "ERROR: API_INTERNAL_URL build arg가 필요합니다 — next.config.ts의 rewrites()가 빌드 시점에 이 값을 읽습니다(docker-compose.yml build.args 참고)." >&2; exit 1; }
RUN pnpm run build

# Node bundles OpenSSL and zlib; keep the C++ packages Sharp needs, not cc's unused SSL stack.
FROM gcr.io/distroless/cc-debian13:nonroot@sha256:08476c244888bfb425bae1ae4dd7c17f093e972aab8426883d97f3c6f280f7c1 AS cpp-runtime
FROM gcr.io/distroless/base-nossl-debian13:nonroot@sha256:e6b0f82595aa1edde72c8054de7a9dca30f0f8f54820c37a167c0ddfc21c5c67 AS runtime
COPY --from=libc-patch /libc-runtime/ /
COPY --from=cpp-runtime --parents /usr/lib/*-linux-*/libgcc_s.so.* /usr/lib/*-linux-*/libgomp.so.* /usr/lib/*-linux-*/libstdc++.so.* /
# Preserve the selected packages' licenses, auxiliary files and scanner inventory at their original paths.
COPY --from=cpp-runtime --parents /usr/share/doc/gcc-14-base /usr/share/doc/libgcc-s1 /usr/share/doc/libgomp1 /usr/share/doc/libstdc++6 /usr/share/gcc /usr/share/gdb /usr/share/lintian/overrides/libgcc-s1 /
COPY --from=cpp-runtime --parents /var/lib/dpkg/status.d/gcc-14-base* /var/lib/dpkg/status.d/libgcc-s1* /var/lib/dpkg/status.d/libgomp1* /var/lib/dpkg/status.d/libstdc++6* /
COPY --from=build /usr/local/bin/node /usr/local/bin/node
COPY --from=build /usr/local/LICENSE /usr/share/licenses/node/LICENSE
ENV PATH=/usr/local/bin:/usr/bin:/bin
ENV NODE_ENV=production
# standalone server.js 는 이 두 env로 바인딩한다. 컨테이너 외부 노출을 위해 0.0.0.0.
ENV PORT=3000
ENV HOSTNAME=0.0.0.0
WORKDIR /app
# Next standalone: 추적된 prod 런타임(server.js + 최소 node_modules)만 담아 devDependencies를 배제한다(#201).
# static 자산(.next/static)과 public/(self-host 폰트 포함)은 standalone에 안 들어가므로 별도 복사한다.
# NEXT_PUBLIC_* 는 빌드타임 인라인이라 runtime env가 필요 없고, next.config 는 server.js에 번들된다.
COPY --from=build /app/.next/standalone ./
COPY --from=build /app/.next/static ./.next/static
COPY --from=build /app/public ./public
USER 65532:65532
# Check bundled TLS/compression and complete C++ inventory without network access.
RUN --network=none ["/usr/local/bin/node", "-e", "const fs=require('node:fs');for(const p of ['gcc-14-base','libgcc-s1','libgomp1','libstdc++6'])if(!fs.existsSync('/var/lib/dpkg/status.d/'+p))throw Error('missing runtime inventory '+p);for(const p of ['libssl3t64','libzstd1','zlib1g'])if(fs.existsSync('/var/lib/dpkg/status.d/'+p))throw Error('unexpected runtime package '+p);require('node:tls').createSecureContext();const z=require('node:zlib'),b=Buffer.from('runtime-compression-check');if(!z.gunzipSync(z.gzipSync(b)).equals(b))throw Error('compression roundtrip failed');console.log('runtime-tls-compression-inventory-ok')"]
# Fail the image build if standalone tracing or native runtime libraries break Sharp.
RUN --network=none ["/usr/local/bin/node", "-e", "if(process.getuid()!==65532||Number(process.versions.node.split('.')[0])!==24)throw Error('runtime must be nonroot Node24');const deadline=setTimeout(()=>{throw Error('runtime Sharp check timed out')},10000);const sharp=require('node:module').createRequire(require.resolve('next'))('sharp');(async()=>{const generated=await sharp({create:{width:1,height:1,channels:4,background:'#000000'}}).resize(2,2).png().toBuffer({resolveWithObject:true});if(generated.info.width!==2||generated.info.height!==2||generated.info.format!=='png'||generated.data.length===0)throw Error('native Sharp output invalid');const brand=await sharp('/app/public/brand/swift-registry-symbol.png').resize(28,28,{fit:'contain'}).png().toBuffer({resolveWithObject:true});if(brand.info.width!==28||brand.info.height!==28||brand.data.length===0)throw Error('brand Sharp output invalid');clearTimeout(deadline);console.log('runtime-native-sharp-ok',process.version,process.getuid(),'brand-28px')})().catch(error=>{console.error(error);process.exit(1)})"]
EXPOSE 3000
CMD ["node", "server.js"]
