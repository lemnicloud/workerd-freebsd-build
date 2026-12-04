# workerd-freebsd-build

FreeBSD amd64 build of Cloudflare's [workerd](https://github.com/cloudflare/workerd) for the Angelbase
`workerd` runtime. Same layout as `pocketbase-freebsd-build` and `vaultwarden-freebsd-build`: a
`Containerfile` that builds the binary inside a FreeBSD 15.1 container, and a release workflow that runs
it in a FreeBSD VM and attaches the artifact to a GitHub release.

workerd has no FreeBSD support upstream, so this repo carries the port as a patch series applied to the
upstream release tag.

```
Containerfile                 builds /app/workerd (stage `output`)
patches/000N-*.patch          FreeBSD patch series for the upstream tag (git format-patch)
tools/freebsd/                helper scripts used by the Containerfile (and for manual builds)
docs/BUILD-FREEBSD.md         manual build on a FreeBSD VM, resource sizing, smoke test, open items
.github/workflows/release.yml build + upload on `release: published`
```

## Patches

| Patch | Content |
|---|---|
| `0001` | `--config=freebsd`, `freebsd-x64`, `freebsd-arm64`; FreeBSD constraint in `BUILD.bazel`, zlib; system-tool toolchains (tar, coreutils, node, esbuild, python); system clang 19 + lld + libc++, no perfetto |
| `0002` | V8 FreeBSD platform patch, zlib aarch64 CPU detection, `rules_python`, `aspect_rules_js`, `rules_rust` patches, Rust FreeBSD triples |
| `0003` | C++ source fixes: endianness, `process.h`, thread id, jsg stack-walker `mcontext`, sqlite metering |
| `0004` | `.bazelrc`: drop a flag unknown to Bazel 9.2 (the FreeBSD `bazel9` package), `--lockfile_mode=update` for `--config=freebsd` |

The series is written for workerd **v1.20261202.1**. A different tag will probably need the patches
rebased (the V8, `rules_*` and Rust patches are tied to the pinned dependency versions in that tag).

## Build and release

Local build (on FreeBSD with podman, or inside the release VM):

```sh
podman build --target output --build-arg VERSION=1.20261202.1 -o type=local,dest=./out -f Containerfile .
./out/workerd --version
```

Release: create a GitHub release whose tag is `v<VERSION>` (e.g. `v1.20261202.1`) and publish it. The
workflow builds amd64 and uploads

```
workerd-v<VERSION>-freebsd-amd64.tar.zst
workerd-v<VERSION>-freebsd-amd64.tar.zst.sha256
```

The tarball contains `workerd-v<VERSION>-freebsd-amd64/workerd`. The Angelbase runtime
(`catalog/workerd/setup/000.sh`) downloads it, checks the sha256 and installs it to `/usr/local/bin`.

## Risk: the build may not fit a GitHub-hosted runner

* The workflow already uses the most a standard hosted runner allows: `timeout-minutes: 360` (the maximum
  for GitHub-hosted jobs), VM `mem: 14336`, `cpu: 4`.
* A `-c opt` workerd build (V8, ICU, Rust crates) needs roughly 12 GB+ RAM and 30-40 GB of disk and takes
  about 1.5-3 h on 6 native cores. The runner's VM has 4 cores and its disk is limited, so it may run out of
  time, memory or space. If that happens, build on a bigger machine (a larger paid runner, or a FreeBSD box
  with `docs/BUILD-FREEBSD.md`) and upload the artifact to the release by hand, using the same names.
* **The port has never completed a build.** It was re-based from an older community port onto
  v1.20261202.1 and checked with `patch --dry-run` only. Expect compile errors from V8 15.9 and the Rust
  crates on the first runs, and expect to fix the series. See `docs/BUILD-FREEBSD.md` ("Open items").
* The Containerfile repins `deps/rust/cargo-bazel-lock.json` at build time (needs network).
* The `aarch64` path (`freebsd-arm64`) exists for trial builds on Apple-silicon VMs; the release workflow builds amd64 only.
