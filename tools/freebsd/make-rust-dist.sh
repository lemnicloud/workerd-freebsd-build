#!/bin/sh
# Repackage the system `rust` package (pkg install rust) as the tarballs rules_rust expects from
# static.rust-lang.org, for triples upstream does not ship (aarch64-unknown-freebsd).
#
# Usage: sh tools/freebsd/make-rust-dist.sh [VERSION_LABEL] [NIGHTLY_DATE] [OUTDIR]
#   VERSION_LABEL  must equal RUST_STABLE_VERSION in build/deps/rust.MODULE.bazel (default 1.97.1).
#                  The content is whatever the system rustc is (e.g. 1.98.1); only the label matters.
#   NIGHTLY_DATE   must equal the date in RUST_NIGHTLY_VERSION (default 2026-07-16). The same system
#                  toolchain is repackaged as "nightly" so rules_rust can resolve its nightly repos
#                  (only fetched if something asks for rustfmt/nightly tools).
#   OUTDIR         default /root/rust-dist (build/deps/rust.MODULE.bazel lists file:///root/rust-dist first).
set -eu

VER=${1:-1.97.1}
NIGHTLY=${2:-2026-07-16}
OUT=${3:-/root/rust-dist}
TRIPLE=$(rustc -vV | sed -n 's/^host: //p')
PREFIX=/usr/local
STAGE=$(mktemp -d /tmp/rust-dist.XXXXXX)
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$OUT" "$OUT/$NIGHTLY"

echo "system rustc: $(rustc --version) ($TRIPLE); stable label $VER; nightly label $NIGHTLY; out $OUT"

# pack <label> <outfile-dir>   e.g. pack 1.97.1 "$OUT"   or   pack nightly "$OUT/$NIGHTLY"
pack() {
    L=$1; D=$2

    # rustc: compiler, driver library, linker helpers
    d="$STAGE/rustc-$L-$TRIPLE/rustc"
    mkdir -p "$d/bin" "$d/lib/rustlib/$TRIPLE"
    cp "$PREFIX/bin/rustc" "$PREFIX/bin/rustdoc" "$d/bin/"
    cp "$PREFIX"/lib/librustc_driver-*.so "$d/lib/"
    [ -d "$PREFIX/lib/rustlib/$TRIPLE/bin" ] && cp -R "$PREFIX/lib/rustlib/$TRIPLE/bin" "$d/lib/rustlib/$TRIPLE/bin"
    tar -C "$STAGE" -cJf "$D/rustc-$L-$TRIPLE.tar.xz" "rustc-$L-$TRIPLE"

    # cargo
    d="$STAGE/cargo-$L-$TRIPLE/cargo"
    mkdir -p "$d/bin"
    cp "$PREFIX/bin/cargo" "$d/bin/"
    tar -C "$STAGE" -cJf "$D/cargo-$L-$TRIPLE.tar.xz" "cargo-$L-$TRIPLE"

    # clippy
    d="$STAGE/clippy-$L-$TRIPLE/clippy-preview"
    mkdir -p "$d/bin"
    cp "$PREFIX/bin/cargo-clippy" "$PREFIX/bin/clippy-driver" "$d/bin/" 2>/dev/null || true
    tar -C "$STAGE" -cJf "$D/clippy-$L-$TRIPLE.tar.xz" "clippy-$L-$TRIPLE"

    # rustfmt (if installed)
    d="$STAGE/rustfmt-$L-$TRIPLE/rustfmt-preview"
    mkdir -p "$d/bin"
    cp "$PREFIX/bin/rustfmt" "$PREFIX/bin/cargo-fmt" "$d/bin/" 2>/dev/null || true
    tar -C "$STAGE" -cJf "$D/rustfmt-$L-$TRIPLE.tar.xz" "rustfmt-$L-$TRIPLE"

    # rust-std
    d="$STAGE/rust-std-$L-$TRIPLE/rust-std-$TRIPLE/lib/rustlib/$TRIPLE"
    mkdir -p "$d"
    cp -R "$PREFIX/lib/rustlib/$TRIPLE/lib" "$d/lib"
    tar -C "$STAGE" -cJf "$D/rust-std-$L-$TRIPLE.tar.xz" "rust-std-$L-$TRIPLE"

    rm -rf "$STAGE"/*-"$L"-"$TRIPLE"
}

pack "$VER" "$OUT"
pack nightly "$OUT/$NIGHTLY"

ls -laR "$OUT"
