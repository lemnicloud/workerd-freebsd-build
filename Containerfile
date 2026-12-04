ARG VERSION=1.20261202.1

FROM docker.io/freebsd/freebsd-toolchain:15.1 AS builder

ARG VERSION

ENV ASSUME_ALWAYS_YES=yes \
    BAZEL_OUT=/var/tmp/bazel-out

# Base toolchain (clang 19, lld, libc++) comes from the image. Everything else is a system tool that the
# FreeBSD toolchains in the patch series point Bazel at, because upstream's hermetic ones are Linux-only.
RUN pkg install -y bazel9 git bash node22 npm-node22 esbuild go-yq python313 openjdk21 zstd rust

RUN set -ex; \
      fetch -o /tmp/src.tar.gz https://github.com/cloudflare/workerd/archive/refs/tags/v${VERSION}.tar.gz; \
      mkdir -p /src; \
      tar -xzf /tmp/src.tar.gz -C /src --strip-components=1

# FreeBSD patch series (git format-patch, applies to the upstream tag)
COPY patches /patches
WORKDIR /src
RUN set -ex; \
      for p in /patches/*.patch; do echo "applying ${p}"; git apply --whitespace=nowarn "${p}"; done

# Helper scripts: tool discovery, cargo-bazel (no prebuilt for FreeBSD), aarch64 Rust toolchain tarballs
COPY tools/freebsd /src/tools/freebsd
RUN set -ex; \
      sh tools/freebsd/build-cargo-bazel.sh; \
      if [ "$(uname -m)" != "amd64" ]; then sh tools/freebsd/make-rust-dist.sh; fi; \
      sh tools/freebsd/setup.sh

# The patches add FreeBSD triples to crate_universe's supported_platform_triples, which invalidates
# deps/rust/cargo-bazel-lock.json, so it is repinned here. Heavy part: V8, ICU and the Rust crates.
RUN set -ex; \
      if [ "$(uname -m)" = "amd64" ]; then cfg=freebsd-x64; else cfg=freebsd-arm64; fi; \
      export JAVA_HOME=$(sed -n 's/.*JAVA_HOME=//p' build/freebsd-local.bazelrc | head -1); \
      bazel --output_user_root=${BAZEL_OUT} fetch --config=${cfg} \
        --repo_env=CARGO_BAZEL_REPIN=1 --repo=@crates_vendor; \
      bazel --output_user_root=${BAZEL_OUT} build --config=${cfg} -c opt \
        --jobs=$(sysctl -n hw.ncpu) --local_resources=memory=HOST_RAM*.85 \
        //src/workerd/server:workerd; \
      mkdir -p /app; \
      cp -L bazel-bin/src/workerd/server/workerd /app/workerd; \
      /app/workerd --version

# podman build --target output -o type=local,dest=./out
FROM scratch AS output
COPY --from=builder /app/ /
