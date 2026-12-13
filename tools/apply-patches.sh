#!/usr/bin/env bash
# Apply the release series to a clean upstream checkout, on any development host.
set -euo pipefail
SRC="${1:?usage: tools/apply-patches.sh /path/to/workerd}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
log() { printf '==> %s\n' "$*" >&2; }

log "upstream $(git -C "${SRC}" rev-parse HEAD)"
grep '^VERSION = ' "${SRC}/build/deps/v8.MODULE.bazel" | sed 's/^/V8 /' || true
log "applying patches"
for patch in "${ROOT}"/patches/*.patch; do
  # The serve socket moved out of wrangler.rs in v1.20261211.1.
  if [[ ${patch##*/} == 0005-* && ! -f ${SRC}/src/workerd/server/cli/project.rs ]]; then
    patch="${ROOT}/patches/legacy/0005-wrangler.patch"
  fi
  log "  ${patch#"${ROOT}"/}"
  git -C "${SRC}" apply --whitespace=nowarn "${patch}"
done
