# Cross-compiling workerd for FreeBSD amd64 on Linux

Release builds run on Linux x86_64 and produce a FreeBSD 15.1 amd64 binary. No FreeBSD machine, VM or
container is involved in the build.

```sh
tools/cross/build.sh 1.20261219.1
# -> artifacts/workerd-v1.20261219.1-freebsd-amd64.tar.zst (+ .sha256)
```

## How it works

Patch `0004` adds `--config=freebsd-cross` (`build/freebsd-cross.bazelrc`) on top of the native FreeBSD
series (`0001`-`0003`; the native-only `patches/native/0001` is not applied):

* **Exec platform stays upstream's Linux setup.** The Linux toolchain, hermetic LLVM 23 over a Debian
  sysroot, plus hermetic node, Python, tar and Rust host tools, builds everything that runs during the
  build. The native port's system-tool toolchains (`/usr/local/bin/node`, esbuild, python, uutils) are not
  used.
* **Target platform** `//build/toolchains/freebsd_cross:freebsd_x86_64` (`@platforms//os:freebsd`,
  `cpu:x86_64`).
* **C/C++ toolchain** `//build/toolchains/freebsd_cross:cc_toolchain`: wrapper scripts run upstream's
  LLVM 23 clang with `--target=x86_64-unknown-freebsd15.1 --sysroot=<FreeBSD sysroot>`, link with lld,
  and use FreeBSD's own libc++ and libcxxrt from the sysroot (dynamic, like the native build). C++
  compiles use the sysroot's libc++ headers, not the toolchain's: LLVM 23's libc++ headers (LLVM 19 in
  FreeBSD 15.1) assume a matching libc++ 23 dylib and reference symbols base's `libc++.so.1` does not
  export, so `cxx_flags` passes `-nostdinc++` plus an explicit `-isystem <sysroot>/usr/include/c++/v1`.
* **Sysroot** `@freebsd_sysroot_x86_64`: Bazel downloads FreeBSD 15.1-RELEASE `base.txz`, pinned to the
  sha256 in the release `MANIFEST` (`3768988b...c18f`), and keeps `lib`, `usr/lib` and `usr/include`.
* **Rust**: `x86_64-unknown-freebsd` is an extra `rules_rust` target triple (std from
  static.rust-lang.org). `tools/cross/build.sh` repins `deps/rust/cargo-bazel-lock.json` for the FreeBSD
  triples after applying the patches (`bazel fetch --repo_env=CARGO_BAZEL_REPIN=1 --repo=@crates_vendor`).
  The lockfile is not carried in a patch, because it changes with every upstream crate update; the repin
  keeps upstream's `Cargo.lock` versions, and the script fails if it would change them.
* **`boring-sys`** generates its BoringSSL bindings with bindgen in a build script on the Linux host.
  Upstream gives it libclang and a sysroot for the Linux triples only, so `0004` adds the same for
  `x86_64-unknown-freebsd` with the FreeBSD sysroot. Without it, bindgen reads the host's `/usr/include`.
  The annotation names clang's header directory by LLVM major version (`lib/clang/23/include`): update it
  when upstream moves to a new LLVM.
* **V8 generator tools** (torque, mksnapshot, bytecode and regexp generators) normally build in the
  *target* configuration, so they would be FreeBSD binaries the Linux host can't run. The V8 patch
  `patches/v8/zzzz-0039-...` builds them in the exec configuration, and `freebsd-cross.bazelrc` mirrors
  upstream's target-only V8 and ICU per-file options for exec. The cost is that V8 compiles twice, once
  for Linux (tools) and once for FreeBSD (the binary).
* **No embedded compile caches.** Upstream builds `gen-compile-cache` for the *target* and runs it during
  the build to embed V8 code caches for the builtin JS bundles (only the target's V8 accepts them). A
  FreeBSD binary can't run on the Linux host, so `--//build/config:gen_compile_cache=false` (added by
  `0004`) makes the bundles embed empty caches. The runtime treats an empty cache as none and compiles
  the builtins from source, so isolates start somewhat slower than upstream's Linux build.
* **Listen backlog 128.** kj calls `listen(fd, SOMAXCONN)`, and FreeBSD's `<sys/socket.h>` defines
  `SOMAXCONN` as 128 (Linux: 4096), so workerd's listen sockets queue at most 128 connections. A
  `-DSOMAXCONN` on the command line can't change that (the header redefines it), so none is set.
* V8 is built with `V8_TARGET_OS_LINUX` on FreeBSD (from the native V8 patch), because V8 has no
  FreeBSD target-OS macro. The OS-specific code keys off `V8_OS_FREEBSD` (`__FreeBSD__`), and the
  target build uses `platform-freebsd.cc`.
* The toolchain and its clang wrapper refer to the sysroot and LLVM repos by their execroot paths,
  `external/+freebsd_sysroot+freebsd_sysroot_x86_64` and `external/toolchains_llvm++llvm+llvm_linux_x86_64_llvm`.
  These are Bazel's canonical repo names for the pinned Bazel 9.3.3. If a new upstream tag changes
  `.bazelversion` and the naming scheme changes, compiles fail with missing headers or a missing clang,
  and the paths in patch `0004` need updating.

## Resources

* Disk: about 40 GB for the Bazel output base, repository cache and checkout.
* RAM: 16 GB is enough with `--jobs=4`-`6` and `--local_resources=memory=HOST_RAM*.7` (the script sets the
  latter). There is no swap on hosted runners, so don't raise `--jobs`.
* Time: V8 is the long pole and compiles twice. Expect several hours on 4 vCPU. The workflow keeps a
  Bazel disk cache in the Actions cache: if the first run hits the time limit, re-run it and it continues
  from the cache. The Actions cache is limited to 10 GB per repository, so the workflow saves only the
  disk cache (the repository cache is re-downloaded) and first trims it to `CACHE_MAX_SIZE` (9 GB,
  uncompressed) with `tools/cross/trim-disk-cache.sh`, deleting the least recently used entries. A
  trimmed entry is only a cache miss on the next run. If a full `-c opt` cache is much larger than that,
  re-runs make less progress each time: use a larger runner or a self-hosted Linux runner.

## Checking a new upstream release

The daily upstream workflow checks the latest stable tag. To check a specific tag manually, run
`gh workflow run upstream.yml -f version=1.20261219.1`. To reproduce it on Linux x86_64, run
`tools/cross/build.sh --check 1.20261219.1`. This runs the regular preparation and lockfile checks
and asks Bazel to analyze the release target with `--nobuild`, then builds the `boring` crate, whose
bindgen build script depends on the FreeBSD sysroot. It skips the full build and packaging.
A failure in `tools/apply-patches.sh` identifies a workerd patch. A failure fetching a Bazel
repository can identify a nested patch, such as the V8 patches inside 0002 and 0004.

## Release workflow

`.github/workflows/release.yml` runs on `ubuntu-24.04` (upstream's LLVM linker needs `libxml2.so.2`, which Ubuntu 26.04 lacks):

1. frees disk space with `mathio/gha-cleanup` v1.1.2 (pinned by commit, `remove-browsers: true`) and puts Bazel on `/mnt`,
2. restores the Bazel disk cache,
3. runs `tools/cross/build.sh "$VERSION"` (step limit 320 min),
4. stops Bazel, trims the disk cache to 9 GB and saves it, even when the build failed or timed out,
5. saves the archive and checksum as a workflow artifact. A separate job verifies the checksum
   and uploads to an already published release, or creates a new release for a manual run with
   `publish=true` on the default branch. Manual runs default to artifact only.

## Checking the binary

`build.sh` fails unless `file` reports `ELF 64-bit ... x86-64 ... FreeBSD`. On a FreeBSD 15 amd64 host:

```sh
tar -xf workerd-v1.20261219.1-freebsd-amd64.tar.zst
./workerd-v1.20261219.1-freebsd-amd64/workerd --version
```

The binary links FreeBSD base's `libc++.so.1`, `libcxxrt.so.1`, `libthr`, `libm` and `libexecinfo`.
Nothing from packages is needed at run time.

## Status

See `README.md` ("Status").
