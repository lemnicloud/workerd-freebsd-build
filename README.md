# workerd-freebsd-build

FreeBSD amd64 build of Cloudflare's [workerd](https://github.com/cloudflare/workerd) for the angelbase
`workerd` runtime. workerd has no FreeBSD support upstream, so this repo carries the port as a patch
series for the upstream release tag, and **cross-compiles it on Linux**: the release workflow runs on a
plain `ubuntu-24.04` runner, with no FreeBSD VM or container.

```
patches/000N-*.patch          FreeBSD patch series for the upstream tag (git format-patch)
patches/native/*.patch        extra patches for the native FreeBSD build only
tools/cross/build.sh          fetch tag, apply patches, cross-build, package the artifact
docs/BUILD-CROSS.md           how the cross build works, resources, checking the binary
.github/workflows/release.yml build + upload on `release: published` (also `workflow_dispatch`)
tools/freebsd/, docs/BUILD-FREEBSD.md   secondary: native build on a FreeBSD host (arm64 trials)
```

## Patches

| Patch | Content |
|---|---|
| `0001` | `--config=freebsd`, `freebsd-x64`, `freebsd-arm64` (native); FreeBSD constraint in `BUILD.bazel`, zlib; system-tool toolchains (tar, coreutils, node, esbuild, python) for native builds |
| `0002` | V8 FreeBSD platform patch (incl. the stack-limit function V8 lacks on FreeBSD), zlib aarch64 CPU detection, `rules_python`, `aspect_rules_js`, `rules_rust` patches, Rust FreeBSD triples |
| `0003` | C++ source fixes: endianness, `process.h`, thread id, jsg stack-walker `mcontext`, sqlite metering |
| `0004` | `--config=freebsd-cross`: Linux x86_64 to FreeBSD x86_64 toolchain over a sha256-pinned FreeBSD 15.1 `base.txz` sysroot, Rust `x86_64-unknown-freebsd` target and repinned crate lockfile, V8 generator tools built for the exec (Linux) host, no embedded V8 compile caches (`--//build/config:gen_compile_cache=false`) |
| `0005` | `workerd serve` on a wrangler config: the socket takes the request's scheme from `X-Forwarded-Proto`, so `request.url` is `https://` behind a TLS-terminating proxy, as on Cloudflare |
| `native/0001` | `.bazelrc`: drop a flag unknown to Bazel 9.2 (the FreeBSD `bazel9` package), `--lockfile_mode=update` for `--config=freebsd`, local Rust tarballs (`/root/rust-dist`) before static.rust-lang.org. Native build only: the cross build uses upstream's Bazel 9.3.3 |

The series is written for workerd **v1.20261202.1**. A different tag will probably need the patches
rebased (the V8, `rules_*` and Rust patches are tied to the pinned dependency versions in that tag).

## Build

On Linux x86_64 (16 GB RAM, about 40 GB free disk):

```sh
tools/cross/build.sh 1.20261202.1
```

It writes `artifacts/workerd-v1.20261202.1-freebsd-amd64.tar.zst` and `.tar.zst.sha256`, and fails
unless the binary is a FreeBSD x86-64 ELF. Details in `docs/BUILD-CROSS.md`.

## Release

Create a GitHub release whose tag is `v<VERSION>` (e.g. `v1.20261202.1`) and publish it. The workflow
cross-compiles on `ubuntu-24.04` and uploads

```
workerd-v<VERSION>-freebsd-amd64.tar.zst
workerd-v<VERSION>-freebsd-amd64.tar.zst.sha256
```

The tarball contains `workerd-v<VERSION>-freebsd-amd64/workerd`. The angelbase runtime
(`catalog/workerd/setup/000.sh`) downloads it, checks the sha256 and installs it to `/usr/local/bin`.
To try a build without a release, run the workflow by hand (`workflow_dispatch`) with a version; the
artifact is kept on the run.

## Status

* The cross build is a spike in progress. Analysis passes and the C++, Rust and V8 compiles run, but
  no build has finished linking yet, and the binary has not been run on FreeBSD yet. Expect fixes.
* V8 compiles twice (Linux copy for the build tools, FreeBSD copy for the binary), so a hosted 4 vCPU
  runner may need more than one run. The workflow saves the Bazel cache even when the build step times
  out, and a re-run continues from it. The Actions cache holds at most 10 GB per repository, so the
  saved cache is trimmed to 9 GB (least recently used first) and each re-run only keeps part of the
  previous progress. For routine releases a larger or self-hosted Linux runner is the safer choice.
* The native path (`docs/BUILD-FREEBSD.md`) has never completed a build either.
