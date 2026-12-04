#!/bin/sh
# Build cargo-bazel from rules_rust source for FreeBSD (no prebuilt binary exists).
#
# Prerequisites: pkg install rust; network access.
# Output: /usr/local/bin/cargo-bazel (installed if run as root)
#
# The source must match the rules_rust version in MODULE.bazel (0.75.0).
# Override with CRATE_UNIVERSE=/path/to/rules_rust/crate_universe.

set -e

RULES_RUST_VERSION="0.75.0"
WORK="${WORK:-/root/cargo-bazel-src}"

echo "=== Building cargo-bazel $RULES_RUST_VERSION for FreeBSD ==="

if [ -z "$CRATE_UNIVERSE" ]; then
    if [ ! -f "$WORK/crate_universe/Cargo.toml" ]; then
        mkdir -p "$WORK"
        echo "  Fetching rules_rust $RULES_RUST_VERSION source..."
        fetch -qo "$WORK/rules_rust.tar.gz" \
          "https://github.com/bazelbuild/rules_rust/releases/download/$RULES_RUST_VERSION/rules_rust-$RULES_RUST_VERSION.tar.gz"
        tar -xzf "$WORK/rules_rust.tar.gz" -C "$WORK" --strip-components=1
    fi
    CRATE_UNIVERSE="$WORK/crate_universe"
fi

echo "  Source: $CRATE_UNIVERSE"
cd "$CRATE_UNIVERSE"
# 2 jobs keeps peak memory low on small VMs
CARGO_BUILD_JOBS="${CARGO_BUILD_JOBS:-2}" cargo build --release --bin cargo-bazel

BINARY="$CRATE_UNIVERSE/target/release/cargo-bazel"
[ -x "$BINARY" ] || { echo "FATAL: build failed, binary not found"; exit 1; }
echo "  Built: $("$BINARY" --version 2>&1 | head -1)"

if [ "$(id -u)" = "0" ]; then
    install -m 755 "$BINARY" /usr/local/bin/cargo-bazel
    echo "  Installed: /usr/local/bin/cargo-bazel"
else
    echo "Install with: sudo install -m 755 $BINARY /usr/local/bin/cargo-bazel"
fi
