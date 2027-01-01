#!/bin/sh
set -eu

FROM="$1"
TO="$2"
MARKER_FILE="${WEBAPP_URL_MARKER_FILE:-/calcom/.cal_webapp_url}"

if [ -z "${TO}" ] || [ "${FROM}" = "${TO}" ]; then
  echo "Nothing to replace, the value is already set to ${TO}."
  exit 0
fi

if [ -f "${MARKER_FILE}" ] && [ "$(cat "${MARKER_FILE}")" = "${TO}" ]; then
  echo "Placeholder already replaced with ${TO} (marker hit)."
  exit 0
fi

SEARCH_DIRS=""
for dir in apps/web/.next/server apps/web/.next/static apps/web/public; do
  if [ -d "${dir}" ]; then
    SEARCH_DIRS="${SEARCH_DIRS} ${dir}"
  fi
done

if [ -z "${SEARCH_DIRS}" ]; then
  echo "No target directories found for placeholder replacement."
  exit 0
fi

echo "Replacing all statically built instances of ${FROM} with ${TO}."

# Escape sed replacement metacharacters (\, &, and delimiter |)
ESCAPED_TO=$(printf '%s' "${TO}" | sed 's/[\\&|]/\\&/g')
# Escape sed search metacharacters for literal matching
ESCAPED_FROM=$(printf '%s' "${FROM}" | sed 's/[][\\.*^$|]/\\&/g')

# shellcheck disable=SC2086
MATCHED_FILES=$(grep -rlF -- "${FROM}" ${SEARCH_DIRS} || true)
if [ -n "${MATCHED_FILES}" ]; then
  printf '%s\n' "${MATCHED_FILES}" | while IFS= read -r file; do
    sed -i "s|${ESCAPED_FROM}|${ESCAPED_TO}|g" "${file}"
  done
fi

printf '%s' "${TO}" > "${MARKER_FILE}"
