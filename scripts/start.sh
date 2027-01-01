#!/bin/sh
set -eu

if [ "${DEBUG_START:-0}" = "1" ]; then
  set -x
fi

APP_DIR="/calcom"
PRISMA_SCHEMA="${APP_DIR}/packages/prisma/schema.prisma"
PRISMA_BIN="${APP_DIR}/migrator/node_modules/.bin/prisma"
SEED_BUNDLE="${APP_DIR}/dist/seed-app-store.cjs"
SERVER_ENTRY="${APP_DIR}/apps/web/server.js"

# Replace baked placeholder URL only when runtime URL differs
if [ -n "${BUILT_NEXT_PUBLIC_WEBAPP_URL:-}" ] && [ -n "${NEXT_PUBLIC_WEBAPP_URL:-}" ] && [ "${BUILT_NEXT_PUBLIC_WEBAPP_URL}" != "${NEXT_PUBLIC_WEBAPP_URL}" ]; then
  "${APP_DIR}/scripts/replace-placeholder.sh" "${BUILT_NEXT_PUBLIC_WEBAPP_URL}" "${NEXT_PUBLIC_WEBAPP_URL}"
fi

SHOULD_MIGRATE="false"
if [ "${RUN_MIGRATIONS:-true}" = "true" ] && [ "${SKIP_DB_MIGRATIONS:-0}" != "1" ]; then
  SHOULD_MIGRATE="true"
fi

SHOULD_SEED="false"
if [ "${RUN_SEED:-true}" = "true" ] && [ "${SKIP_APP_STORE_SEED:-0}" != "1" ]; then
  SHOULD_SEED="true"
fi

wait_for_db() {
  timeout_secs="${WAIT_FOR_DB_TIMEOUT:-30}"
  target="${DATABASE_HOST:-}"

  if [ -z "${target}" ] && [ -n "${DATABASE_URL:-}" ]; then
    target=$(node -e "const u = new URL(process.env.DATABASE_URL); console.log(u.hostname + ':' + (u.port || '5432'));")
  fi

  if [ -z "${target}" ]; then
    echo "DATABASE_HOST and DATABASE_URL are both empty; skipping DB readiness check."
    return 0
  fi

  node -e '
const net = require("node:net");
const target = process.argv[1];
const timeoutSec = Number(process.argv[2] || 30);
const lastColon = target.lastIndexOf(":");
const host = lastColon > -1 ? target.slice(0, lastColon) : target;
const port = lastColon > -1 ? Number(target.slice(lastColon + 1)) : 5432;
const deadline = Date.now() + timeoutSec * 1000;

const attempt = () => {
  const socket = net.createConnection({ host, port });
  socket.setTimeout(1000);
  socket.once("connect", () => {
    socket.destroy();
    console.log(`Database reachable at ${host}:${port}`);
    process.exit(0);
  });
  const onFail = () => {
    socket.destroy();
    if (Date.now() >= deadline) {
      console.error(`Timed out waiting for database at ${host}:${port} after ${timeoutSec}s`);
      process.exit(1);
    }
    setTimeout(attempt, 500);
  };
  socket.once("error", onFail);
  socket.once("timeout", onFail);
};
attempt();
' "${target}" "${timeout_secs}"
}

if [ "${SHOULD_MIGRATE}" = "true" ] || [ "${SHOULD_SEED}" = "true" ]; then
  wait_for_db

  if [ "${SHOULD_MIGRATE}" = "true" ]; then
    if [ -x "${PRISMA_BIN}" ]; then
      "${PRISMA_BIN}" migrate deploy --schema "${PRISMA_SCHEMA}"
    else
      echo "Prisma binary not found at ${PRISMA_BIN}; falling back to npx prisma."
      npx prisma migrate deploy --schema "${PRISMA_SCHEMA}"
    fi
  fi

  if [ "${SHOULD_SEED}" = "true" ]; then
    if [ -f "${SEED_BUNDLE}" ]; then
      node "${SEED_BUNDLE}"
    else
      echo "Seed bundle not found at ${SEED_BUNDLE}; skipping app-store seed."
    fi
  fi
fi

exec node "${SERVER_ENTRY}"
