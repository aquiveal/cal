# syntax=docker/dockerfile:1.7

FROM node:22-slim AS base
WORKDIR /calcom
RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates openssl \
  && rm -rf /var/lib/apt/lists/*

FROM --platform=$BUILDPLATFORM base AS manifests
COPY . .
RUN mkdir -p /calcom/manifests \
  && find . -name "package.json" -not -path "./node_modules/*" -not -path "./.yarn/*" \
    -exec cp --parents {} /calcom/manifests/ \;

FROM --platform=$BUILDPLATFORM base AS deps
COPY .yarnrc.yml ./
COPY .yarn ./.yarn
COPY yarn.lock ./
COPY --from=manifests /calcom/manifests/ ./
RUN --mount=type=cache,id=cal-yarn-cache,target=/calcom/.yarn/cache,sharing=locked \
  yarn install --immutable --mode=skip-build

FROM --platform=$BUILDPLATFORM deps AS builder

ARG NEXT_PUBLIC_LICENSE_CONSENT
ARG NEXT_PUBLIC_WEBSITE_TERMS_URL
ARG NEXT_PUBLIC_WEBSITE_PRIVACY_POLICY_URL
ARG CALCOM_TELEMETRY_DISABLED
ARG NEXT_PUBLIC_API_V2_URL
ARG CSP_POLICY
ARG NEXT_PUBLIC_SINGLE_ORG_SLUG
ARG ORGANIZATIONS_ENABLED
ARG MAX_OLD_SPACE_SIZE=4096
ARG SKIP_TYPECHECK=0
ARG DISABLE_SOURCE_MAPS=0
ARG EMBED_FINGERPRINT=docker

ENV NEXT_PUBLIC_WEBAPP_URL=http://NEXT_PUBLIC_WEBAPP_URL_PLACEHOLDER \
  NEXT_PUBLIC_API_V2_URL=$NEXT_PUBLIC_API_V2_URL \
  NEXT_PUBLIC_LICENSE_CONSENT=$NEXT_PUBLIC_LICENSE_CONSENT \
  NEXT_PUBLIC_WEBSITE_TERMS_URL=$NEXT_PUBLIC_WEBSITE_TERMS_URL \
  NEXT_PUBLIC_WEBSITE_PRIVACY_POLICY_URL=$NEXT_PUBLIC_WEBSITE_PRIVACY_POLICY_URL \
  CALCOM_TELEMETRY_DISABLED=$CALCOM_TELEMETRY_DISABLED \
  DATABASE_URL=postgresql://placeholder:placeholder@localhost:5432/placeholder \
  DATABASE_DIRECT_URL=postgresql://placeholder:placeholder@localhost:5432/placeholder \
  NEXTAUTH_SECRET=build-only-placeholder \
  CALENDSO_ENCRYPTION_KEY=build-only-placeholder \
  NEXT_PUBLIC_SINGLE_ORG_SLUG=$NEXT_PUBLIC_SINGLE_ORG_SLUG \
  ORGANIZATIONS_ENABLED=$ORGANIZATIONS_ENABLED \
  NODE_OPTIONS=--max-old-space-size=${MAX_OLD_SPACE_SIZE} \
  BUILD_STANDALONE=true \
  NEXT_TELEMETRY_DISABLED=1 \
  SKIP_TYPECHECK=$SKIP_TYPECHECK \
  DISABLE_SOURCE_MAPS=$DISABLE_SOURCE_MAPS \
  CSP_POLICY=$CSP_POLICY

COPY apps/web ./apps/web
COPY packages ./packages
COPY turbo.json i18n.json ./
COPY scripts/seed-app-store.ts ./scripts/seed-app-store.ts

RUN HUSKY=0 yarn rebuild
RUN yarn workspace @calcom/prisma exec prisma generate
RUN yarn workspace @calcom/trpc run build
RUN NEXT_PUBLIC_EMBED_FINGER_PRINT="${EMBED_FINGERPRINT}" \
  NEXT_PUBLIC_EMBED_VERSION="$(node -p "require('./packages/embeds/embed-core/package.json').version")" \
  yarn --cwd packages/embeds/embed-core workspace @calcom/embed-core run __build
RUN yarn --cwd apps/web workspace @calcom/web run copy-app-store-static
RUN --mount=type=cache,id=cal-next-cache,target=/calcom/apps/web/.next/cache,sharing=locked \
  yarn --cwd apps/web exec next build
RUN node_modules/.bin/esbuild scripts/seed-app-store.ts \
  --bundle \
  --platform=node \
  --target=node22 \
  --format=cjs \
  --outfile=dist/seed-app-store.cjs

FROM base AS migrator-deps
WORKDIR /calcom/migrator
RUN --mount=type=cache,id=cal-migrator-npm-cache,target=/root/.npm,sharing=locked \
  npm install --no-save --omit=dev --no-audit --no-fund prisma@6.16.1

FROM base AS migrator
WORKDIR /calcom
ENV NODE_ENV=production
COPY --from=migrator-deps /calcom/migrator/node_modules ./migrator/node_modules
COPY --from=builder /calcom/packages/prisma/schema.prisma ./packages/prisma/schema.prisma
COPY --from=builder /calcom/packages/prisma/migrations ./packages/prisma/migrations
COPY --from=builder /calcom/dist/seed-app-store.cjs ./dist/seed-app-store.cjs
CMD ["/calcom/migrator/node_modules/.bin/prisma", "migrate", "deploy", "--schema", "/calcom/packages/prisma/schema.prisma"]

FROM base AS runner
WORKDIR /calcom

ARG NEXT_PUBLIC_WEBAPP_URL=http://localhost:3000

ENV NODE_ENV=production \
  HOSTNAME=0.0.0.0 \
  PORT=3000 \
  NEXT_TELEMETRY_DISABLED=1 \
  BUILT_NEXT_PUBLIC_WEBAPP_URL=http://NEXT_PUBLIC_WEBAPP_URL_PLACEHOLDER \
  NEXT_PUBLIC_WEBAPP_URL=$NEXT_PUBLIC_WEBAPP_URL \
  RUN_MIGRATIONS=true \
  RUN_SEED=true

COPY --from=builder /calcom/apps/web/.next/standalone ./
COPY --from=builder /calcom/apps/web/.next/static ./apps/web/.next/static
COPY --from=builder /calcom/apps/web/public ./apps/web/public
COPY --from=builder /calcom/dist/seed-app-store.cjs ./dist/seed-app-store.cjs
COPY --from=builder /calcom/packages/prisma/schema.prisma ./packages/prisma/schema.prisma
COPY --from=builder /calcom/packages/prisma/migrations ./packages/prisma/migrations
COPY --from=builder /calcom/packages/i18n/locales ./packages/i18n/locales
COPY --from=migrator-deps /calcom/migrator/node_modules ./migrator/node_modules
COPY scripts/start.sh scripts/replace-placeholder.sh ./scripts/
RUN chmod +x /calcom/scripts/start.sh /calcom/scripts/replace-placeholder.sh

EXPOSE 3000

HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=5 \
  CMD node -e "fetch('http://127.0.0.1:3000/').then((r)=>process.exit(r.status<500?0:1)).catch(()=>process.exit(1))"

CMD ["/calcom/scripts/start.sh"]
