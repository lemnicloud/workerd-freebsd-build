#!/usr/bin/env bash
# Cross-compile workerd for FreeBSD 15.1 amd64 on Linux x86_64 and package the release artifact.
#
#   tools/cross/build.sh [--check] [VERSION]  (default: 1.20261219.1)
#   --check runs through Bazel analysis and builds the boring crate, without the full build or packaging.
#
# Steps: fetch the upstream tag, apply patches/*.patch, repin the crate lockfile, run
# `bazelisk build --config=freebsd-cross -c opt //src/workerd/server:workerd`, check the binary is a
# FreeBSD ELF and write artifacts/workerd-v<VERSION>-freebsd-amd64.tar.zst and .tar.zst.sha256. The
# archive holds the binary and upstream's LICENSE (and NOTICE, when the tag has one).
# The FreeBSD sysroot (15.1-RELEASE base.txz, sha256-pinned) and the LLVM toolchain are fetched by Bazel.
#
# Environment:
#   WORK_DIR    checkout location            (default: <repo>/work)
#   OUT_DIR     artifact directory           (default: <repo>/artifacts)
#   BAZEL_ARGS  extra bazel build options    (e.g. "--jobs=4 --disk_cache=/mnt/bazel-disk")
#   BAZEL_FETCH_ARGS  extra bazel fetch options, for the lockfile repin (e.g. "--repository_cache=/mnt/bazel-repo")
#   BAZEL_STARTUP_ARGS  bazel startup options (e.g. "--output_user_root=/mnt/bazel")
# Needs: git, curl, file, zstd, sha256sum, tar. Bazelisk is downloaded if it is not on PATH.
set -euo pipefail

check=false
if [[ ${1:-} == --check ]]; then
  check=true
  shift
fi
VERSION="${1:-${VERSION:-1.20261219.1}}"
VERSION="${VERSION#v}"
if [[ $# -gt 1 || ! $VERSION =~ ^[0-9]+\.[0-9]{8}\.[0-9]+$ ]]; then
  echo "expected a workerd release version such as 1.20261219.1" >&2
  exit 2
fi
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WORK_DIR="${WORK_DIR:-${ROOT}/work}"
OUT_DIR="${OUT_DIR:-${ROOT}/artifacts}"
SRC="${WORK_DIR}/workerd"
NAME="workerd-v${VERSION}-freebsd-amd64"

BAZELISK_VERSION="v1.31.0"
BAZELISK_SHA256="37c6c243a5a0d2cb6a16a74012c108c47ae9eb5c0455251881e66e7f393a4ce1"

log() { printf '==> %s\n' "$*" >&2; }

if [ "$(uname -s)-$(uname -m)" != "Linux-x86_64" ]; then
  echo "tools/cross/build.sh runs on Linux x86_64 only (the cross toolchain uses Linux x86_64 LLVM)" >&2
  exit 1
fi

mkdir -p "${WORK_DIR}" "${OUT_DIR}"

if command -v bazelisk >/dev/null 2>&1; then
  BAZELISK="$(command -v bazelisk)"
else
  BAZELISK="${WORK_DIR}/bazelisk"
  if [ ! -x "${BAZELISK}" ]; then
    log "downloading bazelisk ${BAZELISK_VERSION}"
    curl -fsSL -o "${BAZELISK}.tmp" \
      "https://github.com/bazelbuild/bazelisk/releases/download/${BAZELISK_VERSION}/bazelisk-linux-amd64"
    echo "${BAZELISK_SHA256}  ${BAZELISK}.tmp" | sha256sum -c - >/dev/null
    chmod +x "${BAZELISK}.tmp" && mv "${BAZELISK}.tmp" "${BAZELISK}"
  fi
fi

log "fetching cloudflare/workerd v${VERSION}"
if [ -d "${SRC}/.git" ]; then
  git -C "${SRC}" fetch -q --depth 1 origin "refs/tags/v${VERSION}:refs/tags/v${VERSION}"
  git -C "${SRC}" -c advice.detachedHead=false checkout -q -f "v${VERSION}"
  git -C "${SRC}" clean -q -fdx -e '/bazel-*'
else
  git -c advice.detachedHead=false clone -q --depth 1 --branch "v${VERSION}" https://github.com/cloudflare/workerd.git "${SRC}"
fi

"$ROOT/tools/apply-patches.sh" "$SRC"

# workerd needs neither Android nor a system JDK. rules_android (a transitive dependency) sets up the
# SDK named by ANDROID_HOME, and fails when the directory is there but empty, as on hosted runners after
# the SDK is deleted to free disk. Bazel uses its embedded JDK.
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_NDK ANDROID_NDK_HOME ANDROID_NDK_ROOT ANDROID_NDK_LATEST_HOME JAVA_HOME
# Stop a server started with the old environment (repository rules see the server's environment).
# shellcheck disable=SC2086
(cd "${SRC}" && "${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} shutdown) || true

cd "${SRC}"

# Patch 0002 adds the FreeBSD triples to crate_universe's supported_platform_triples, which invalidates
# upstream's deps/rust/cargo-bazel-lock.json. The lockfile is regenerated here, not carried in a patch:
# it changes whenever upstream changes a Rust dependency, and a patched copy would stop applying. The
# repin only updates the workspace crates, so crate versions stay those of upstream's Cargo.lock.
log "repinning deps/rust/cargo-bazel-lock.json for the FreeBSD triples"
# shellcheck disable=SC2086
"${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} fetch \
  --config=freebsd-cross \
  ${BAZEL_FETCH_ARGS:-} \
  --repo_env=CARGO_BAZEL_REPIN=1 \
  --repo=@crates_vendor
if ! git diff --quiet -- deps/rust/Cargo.lock; then
  echo "the repin changed deps/rust/Cargo.lock; crate versions would differ from upstream's" >&2
  git diff --stat -- deps/rust/Cargo.lock >&2
  exit 1
fi
if git diff --quiet -- deps/rust/cargo-bazel-lock.json; then
  log "  lockfile unchanged"
else
  log "  lockfile updated ($(git diff --shortstat -- deps/rust/cargo-bazel-lock.json))"
fi

if [[ $check == true ]]; then
  log "checking FreeBSD target and dependency patches"
  # shellcheck disable=SC2086
  "${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} build --config=freebsd-cross -c opt \
    ${BAZEL_ARGS:-} --nobuild //src/workerd/server:workerd
  # Analysis doesn't run crate build scripts. boring-sys's runs bindgen against the FreeBSD sysroot, so
  # build it here instead of finding out during the full build.
  log "building the boring crate"
  # shellcheck disable=SC2086
  "${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} build --config=freebsd-cross -c opt \
    ${BAZEL_ARGS:-} @crates_vendor//boring
  exit 0
fi

log "building (this takes hours on a small machine)"
# shellcheck disable=SC2086
"${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} build \
  --config=freebsd-cross -c opt \
  --local_resources=memory=HOST_RAM*.7 \
  ${BAZEL_ARGS:-} \
  //src/workerd/server:workerd

# shellcheck disable=SC2086
BIN="$("${BAZELISK}" ${BAZEL_STARTUP_ARGS:-} cquery --config=freebsd-cross -c opt --output=files //src/workerd/server:workerd 2>/dev/null | head -n1)"
BIN="${SRC}/${BIN}"
test -f "${BIN}"
desc="$(file -b "${BIN}")"
echo "${desc}"
case "${desc}" in
  *ELF\ 64-bit*x86-64*FreeBSD*) ;;
  *) echo "unexpected binary type: ${desc}" >&2; exit 1 ;;
esac

log "packaging ${NAME}.tar.zst"
staging="$(mktemp -d)"
trap 'rm -rf "${staging}"' EXIT
mkdir "${staging}/${NAME}"
cp "${BIN}" "${staging}/${NAME}/workerd"
chmod 755 "${staging}/${NAME}/workerd"
install -m 644 "${SRC}/LICENSE" "${staging}/${NAME}/LICENSE"
if [ -f "${SRC}/NOTICE" ]; then
  install -m 644 "${SRC}/NOTICE" "${staging}/${NAME}/NOTICE"
fi
tar -cf "${staging}/archive.tar" -C "${staging}" "${NAME}"
rm -f "${OUT_DIR}/${NAME}.tar.zst"
zstd -T0 -19 -q -o "${OUT_DIR}/${NAME}.tar.zst" "${staging}/archive.tar"
(cd "${OUT_DIR}" && sha256sum "${NAME}.tar.zst" > "${NAME}.tar.zst.sha256")
cat "${OUT_DIR}/${NAME}.tar.zst.sha256"
