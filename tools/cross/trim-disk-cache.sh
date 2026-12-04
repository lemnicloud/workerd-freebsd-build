#!/usr/bin/env bash
# Trim a Bazel disk cache to at most MAX_SIZE, deleting the least recently used files first.
#
#   tools/cross/trim-disk-cache.sh DIR MAX_SIZE        (MAX_SIZE in bytes or with K/M/G/T, e.g. 9G)
#
# Bazel bumps a disk cache file's mtime when it uses it, so mtime orders the entries by last use. A
# trimmed entry is only a cache miss later: Bazel treats an action result whose outputs are missing
# as not cached and rebuilds it. Stop the Bazel server first so nothing writes during the trim.
# Linux (GNU find, numfmt) only.
set -euo pipefail

dir="${1:?usage: trim-disk-cache.sh DIR MAX_SIZE}"
max="$(numfmt --from=iec "${2:?usage: trim-disk-cache.sh DIR MAX_SIZE}")"

[ -d "${dir}" ] || { echo "no disk cache at ${dir}"; exit 0; }

before="$(du -sb "${dir}" | cut -f1)"
# Newest first; once the running total passes the limit, delete everything older.
find "${dir}" -type f -printf '%T@ %s %p\n' \
  | sort -rn \
  | awk -v max="${max}" '{ total += $2; if (total > max) print $3 }' \
  | xargs -r rm -f
after="$(du -sb "${dir}" | cut -f1)"

echo "disk cache ${dir}: $(numfmt --to=iec "${before}") -> $(numfmt --to=iec "${after}") (limit $(numfmt --to=iec "${max}"))"
