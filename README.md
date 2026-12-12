# workerd-freebsd-build

[![Release workflow](https://github.com/lemnicloud/workerd-freebsd-build/actions/workflows/release.yml/badge.svg)](https://github.com/lemnicloud/workerd-freebsd-build/actions/workflows/release.yml)
[![License: BSD-3-Clause](https://img.shields.io/badge/license-BSD--3--Clause-blue.svg)](LICENSE)

Patches and tooling to build Cloudflare's [workerd](https://github.com/cloudflare/workerd) for FreeBSD amd64.

workerd has no FreeBSD support upstream. This repository carries the port as a patch series against an upstream release tag and cross-compiles it on Linux: the release workflow runs on a plain `ubuntu-24.04` runner, with no FreeBSD VM or container.

It is used by [angelbase](https://angelbase.ai.id), a Heroku/fly.io-style platform that runs services in FreeBSD jails, for its `workerd` runtime. The runtime definition lives in the [`runtimes`](https://github.com/lemnicloud/runtimes/tree/master/catalog/workerd) catalog, which downloads the release archive; [`workerd-example-service`](https://github.com/lemnicloud/workerd-example-service) is a Worker for testing a build. See the [user documentation](https://angelbase.ai.id/docs/) for the platform. Anyone who needs a FreeBSD workerd can use the releases directly.

## Status

- Current target: workerd **v1.20261207.1**. Patch `0004` (the cross toolchain) was rebased onto it. Earlier runs for that tag failed at link time with undefined libc++ symbols (`std::__1::__hash_memory`): C++ was compiled against LLVM 23's libc++ headers but linked against the older libc++ in the FreeBSD 15.1 sysroot. Patch `0004` now compiles against the sysroot's libc++ headers, and the release workflow run for `v1.20261207.1` on that commit succeeded and attached the archive to the release.
- The workflow's `workflow_dispatch` default and the `build.sh` default still name `1.20261202.1`; the release tag always selects the version that is built.
- The Linux cross build is the release path: V8 compiles twice, and a hosted 4 vCPU runner may need more than one run. Check the [workflow runs](https://github.com/lemnicloud/workerd-freebsd-build/actions/workflows/release.yml) for the tag you need.
- The native FreeBSD path is secondary and has less coverage; its full build has never been run.
- A workerd version bump is a patch rebase, not just a version change. Test `/api/all` in [`workerd-example-service`](https://github.com/lemnicloud/workerd-example-service) against the new binary before releasing it.

## Layout

```text
patches/000N-*.patch          FreeBSD patch series for the upstream tag (git format-patch)
patches/native/*.patch        extra patches for the native FreeBSD build only
tools/cross/build.sh          fetch tag, apply patches, cross-build, package the artifact
docs/BUILD-CROSS.md           how the cross build works, resources, checking the binary
docs/BUILD-FREEBSD.md         native build on a FreeBSD host (secondary, arm64 trials)
.github/workflows/release.yml build + upload on `release: published` (also `workflow_dispatch`)
```

## Artifact

Releases are tagged `v<VERSION>` (for example `v1.20261207.1`) and publish:

```text
workerd-v<VERSION>-freebsd-amd64.tar.zst
workerd-v<VERSION>-freebsd-amd64.tar.zst.sha256
```

The tarball's top-level directory is `workerd-v<VERSION>-freebsd-amd64/` and contains `workerd`, a FreeBSD 15.1 x86-64 ELF, plus upstream's `LICENSE` and, when the tag has one, `NOTICE`. The angelbase runtime's `setup/000.sh` downloads it, verifies the SHA-256, and installs the binary to `/usr/local/bin/workerd`.

## Build

On Linux x86_64 (16 GB RAM, about 40 GB free disk):

```sh
tools/cross/build.sh 1.20261207.1
```

It writes `artifacts/workerd-v1.20261207.1-freebsd-amd64.tar.zst` and `.tar.zst.sha256`, and fails unless the binary is a FreeBSD x86-64 ELF.

Requirements: `git`, `curl`, `file`, `zstd`, `sha256sum`, `tar`, and network access to fetch the upstream tag, the FreeBSD 15.1 `base.txz` sysroot, LLVM and Rust. Bazelisk is downloaded if it is not on `PATH`. The script refuses to run on anything other than Linux x86_64.

V8 compiles twice — once for the Linux build tools and once for the FreeBSD binary — so expect several hours on 4 vCPU. See [`docs/BUILD-CROSS.md`](docs/BUILD-CROSS.md) for the toolchain, sysroot and Bazel cache details.

## Release

Create a GitHub release whose tag is `v<VERSION>` (for example `v1.20261207.1`) and publish it. The workflow cross-compiles on `ubuntu-24.04` and uploads the tarball and checksum.

To try a build without a release, run the workflow by hand (`workflow_dispatch`) with a version; the artifact is kept on the run. A hosted 4 vCPU runner may need more than one attempt: the workflow saves the Bazel disk cache even when the build step times out, and a re-run continues from it. The Actions cache is limited to 10 GB per repository, so the saved cache is trimmed to 9 GB (least recently used first) and each re-run keeps part of the previous progress. For routine releases a larger or self-hosted Linux runner is safer.

## Patches

| Patch | Content |
|---|---|
| `0001` | `--config=freebsd`, `freebsd-x64`, `freebsd-arm64` (native); FreeBSD constraint in `BUILD.bazel`, zlib; system-tool toolchains (tar, coreutils, node, esbuild, python) for native builds |
| `0002` | V8 FreeBSD platform patch (including the stack-limit function V8 lacks on FreeBSD), zlib aarch64 CPU detection, `rules_python`, `aspect_rules_js`, `rules_rust` patches, Rust FreeBSD triples |
| `0003` | C++ source fixes: endianness, `process.h`, thread id, jsg stack-walker `mcontext`, sqlite metering |
| `0004` | `--config=freebsd-cross`: Linux x86_64 to FreeBSD x86_64 toolchain over a SHA-256-pinned FreeBSD 15.1 `base.txz` sysroot, Rust `x86_64-unknown-freebsd` target (the crate lockfile is repinned by `tools/cross/build.sh`, not patched), V8 generator tools built for the exec (Linux) host, no embedded V8 compile caches (`--//build/config:gen_compile_cache=false`) |
| `0005` | `workerd serve` on a wrangler config: the socket takes the request's scheme from `X-Forwarded-Proto`, so `request.url` is `https://` behind a TLS-terminating proxy, as on Cloudflare |
| `native/0001` | `.bazelrc`: drop a flag unknown to Bazel 9.2 (the FreeBSD `bazel9` package), `--lockfile_mode=update` for `--config=freebsd`, local Rust tarballs (`/root/rust-dist`) before static.rust-lang.org. Native build only: the cross build uses upstream's Bazel 9.3.3 |

The series is maintained against workerd **v1.20261207.1** (see Status). A different tag will probably need the patches rebased: the V8, `rules_*` and Rust patches are tied to the pinned dependency versions in that tag.

## Native FreeBSD build

A native build path also exists, mainly for arm64 trials:

```text
tools/freebsd/                helper scripts
docs/BUILD-FREEBSD.md         requirements and steps
```

It is secondary to the cross build and uses the FreeBSD `bazel9` package. See the document for current limitations.

## Contributing

Issues and pull requests are welcome. Patches are plain `git format-patch` output against the upstream tag; say which tag you tested against, and keep a patch to one concern. Rebases onto a new workerd tag are the most useful contribution. Cross builds take hours, so describe how you verified a change.

## Security

Report vulnerabilities in this repository's patches, scripts or published binaries privately as described in [SECURITY.md](SECURITY.md). Vulnerabilities in workerd itself go to Cloudflare, as that file explains.

## License

The build scripts, documentation and patch series in this repository are BSD-3-Clause; see [LICENSE](LICENSE).

workerd is Apache-2.0 upstream. The release archive contains the binary together with upstream's `LICENSE` (and `NOTICE` when the tag has one); keep them with any redistribution. The binary built from the patched source remains under upstream's license.
