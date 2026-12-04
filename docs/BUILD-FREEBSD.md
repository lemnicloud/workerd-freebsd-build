# Building workerd on FreeBSD (arm64 test build on `macbsd`)

> **Secondary, manual path.** Releases are cross-compiled on Linux, see `docs/BUILD-CROSS.md`.
> This native build is kept for arm64 trial builds and for checking the port on a real FreeBSD host.
> It needs patches 0001-0003 plus `patches/native/0004` (FreeBSD's `bazel9` package is 9.2.0, so the patch drops
> a 9.3-only flag). 0005, the cross toolchain, is harmless here but unused. `tools/cross/build.sh` applies
> only `patches/*.patch`, so the cross build keeps upstream's `.bazelrc` unchanged.

Target: `bazel build //src/workerd/server:workerd` natively on FreeBSD 15.x. This is the port of
workerd v1.20261202.1 (branch `freebsd-rebase`). **Status: environment prepared, full build never run.**
Expect compile errors from V8 15.9 / the Rust crates the first time; see "Open items" at the end.

The VM is `macbsd` (`ssh root@192.168.64.11`), a UTM/QEMU arm64 guest on the Mac with hvf
(native speed). The source is in `/root/workerd`. The production runner host is amd64, so an arm64
binary is only a porting/trial build.

## 0. Resources: resize the VM first

`macbsd` shipped as 2 GB RAM, 2 cores, 20 GB disk (ZFS pool ~8 GB free). That is not enough: V8
compile jobs use 1.5-2.5 GB each and a `-c opt` build tree plus external deps is 30-40 GB.

| | now | needed |
|---|---|---|
| RAM | 2 GB | **12 GB** (8 GB works with `--jobs=3`) |
| CPU | 2 | **6** |
| Disk | 20 GB | **80 GB** (60 GB minimum) |

The Mac has 16 GB RAM, so shut down `macintelbsd` (6 GB) while building.

On the Mac:

```sh
# 1. stop the guest
ssh root@192.168.64.11 'shutdown -p now'

# 2. grow the disk image (sparse qcow2; the Mac drive has >200 GB free)
cd "/Volumes/ANGELDRIVE/UTM/FreeBSD.utm/Data"
qemu-img resize 184FA0AE-7C3D-4ACE-8975-8E98EFB63B9A.qcow2 80G

# 3. RAM and CPUs: UTM -> select "FreeBSD" -> Edit -> System:
#      Memory = 12288 MB, CPU Cores = 6      (then Save)
#    Without the GUI: quit UTM, then edit "/Volumes/ANGELDRIVE/UTM/FreeBSD.utm/config.plist":
#      <key>MemorySize</key> <integer>12288</integer>
#      <key>CPUCount</key>   <integer>6</integer>
# 4. start the VM in UTM
```

After boot, in the guest (the ZFS partition is the last one, so it grows in place):

```sh
ssh root@192.168.64.11
gpart recover vtbd0
gpart resize -i 3 vtbd0
zpool online -e zroot vtbd0p3
zpool list zroot            # SIZE should now be ~75 GB
sysctl hw.physmem hw.ncpu
```

## 1. Environment (already done on macbsd)

Installed with `pkg`: `bazel9 git bash node22 npm-node22 esbuild go-yq python313 openjdk21 zstd rust tmux`
(+ dependencies). Plus two things built by hand:

* `/usr/local/bin/cargo-bazel` (0.18.0), built from rules_rust 0.75.0 `crate_universe`
  (`sh tools/freebsd/build-cargo-bazel.sh`, about 9 min on 2 cores).
* `/root/rust-dist/*.tar.xz`: the system `rust` package repackaged as the toolchain tarballs rules_rust
  downloads from static.rust-lang.org, because **`aarch64-unknown-freebsd` has no official Rust dist**
  (`sh tools/freebsd/make-rust-dist.sh`). The label is `1.97.1` (must equal `RUST_STABLE_VERSION`);
  the content is the system rustc.

On a fresh VM: `sh tools/freebsd/setup.sh` checks every tool and writes `build/freebsd-local.bazelrc`
(JAVA_HOME, cargo-bazel path, Python, NODE_PATH).

## 2. Build

```sh
ssh root@192.168.64.11
cd /root/workerd
sh tools/freebsd/setup.sh               # regenerates build/freebsd-local.bazelrc, prints the ready line
tmux new -s wbuild                      # survives ssh drops; reattach: tmux attach -t wbuild
```

Inside tmux. First, once: repin the crate lockfile (the FreeBSD triples were added to
`supported_platform_triples`, which invalidates `deps/rust/cargo-bazel-lock.json`):

```sh
bazel fetch --config=freebsd-arm64 --repo_env=CARGO_BAZEL_REPIN=1 --repo=@crates_vendor
git status --short deps/rust/           # cargo-bazel-lock.json changes; commit it
```

Then the build. `--jobs` = min(cores, RAM_GB / 2); `--local_resources` tells Bazel how much RAM it may plan with:

```sh
bazel build --config=freebsd-arm64 -c opt \
    --jobs=6 --local_resources=memory=HOST_RAM*.85 \
    --keep_going \
    //src/workerd/server:workerd 2>&1 | tee /root/workerd-build.log
```

By VM size: 12 GB / 6 cores -> `--jobs=6`; 8 GB / 4 cores -> `--jobs=3`. Below 8 GB is not realistic for V8
(the original 2 GB VM gets OOM-killed; `--jobs=1` on swap would take days and probably still fail).

Unattended alternative (no tmux):

```sh
cd /root/workerd && nohup bazel build --config=freebsd-arm64 -c opt --jobs=6 \
  --local_resources=memory=HOST_RAM*.85 --keep_going //src/workerd/server:workerd \
  > /root/workerd-build.log 2>&1 &
```

Expect it to be slow: V8 + ICU + the Rust crates is roughly 1.5-3 h on 6 arm64 cores. The first run also
downloads V8, npm packages, crates and other external repos; the Mac's internet measured only
0.1-0.4 MB/s on 2026-12-04, so fetching may be the slowest part.

### Check progress

```sh
tail -f /root/workerd-build.log               # "[1,234 / 6,789] ..." = done / total actions
grep -c ' ERROR' /root/workerd-build.log
du -sh $(bazel info output_base)
top -o res                                    # clang/rustc RSS; if swap grows, lower --jobs
swapinfo -h; df -h /
```

If jobs get killed (`Killed`, `std::bad_alloc`, `signal 9`): `bazel shutdown`, re-run with a lower
`--jobs`; Bazel resumes from its action cache.

### Result

```
/root/workerd/bazel-bin/src/workerd/server/workerd      # stripped (--strip=always) FreeBSD arm64 ELF
```

## 3. Smoke test

```sh
W=/root/workerd/bazel-bin/src/workerd/server/workerd
file $W && ldd $W
$W --version                  # prints the newest supported compatibility date
$W --help | head

# serve the hello-world sample on :8080
cd /root/workerd/samples/helloworld
$W serve config.capnp --verbose &
sleep 2; fetch -qo - http://127.0.0.1:8080/; kill %1
```

From the Mac: `$W serve config.capnp --socket-addr=http=0.0.0.0:8787` then `curl http://192.168.64.11:8787/`.

Packaging for the runtime (what a `lemnicloud/workerd-freebsd-build` repo would produce):
`workerd-v<VER>-freebsd-<arch>.tar.zst` + `.sha256`. The production host is amd64, so the shipping build
is cross-compiled on Linux instead (`tools/cross/build.sh`, `docs/BUILD-CROSS.md`); `macintelbsd` is
TCG-emulated and only useful to smoke-test the binary.

## Open items / unverified

Everything below was checked by reading and `patch --dry-run` only; no Bazel build has run on FreeBSD yet.

* Patches re-based from the community port onto 1.20261202.1: C++ (`endianness`, `process.h`,
  `worker.c++`, `jsg/setup.c++`, `sqlite-metering`), `.bazelrc`, root `BUILD.bazel`, zlib config
  (+ new aarch64 CPU-feature patch `patches/zlib/0002`), V8 FreeBSD platform patch
  (`patches/v8/zzzz-0038-...`, renamed so it sorts after all upstream V8 patches), `rules_python` 2.5.1,
  `aspect_rules_js` 3.6.1, `rules_rust` 0.75.0 (`patches/rules_rust/0005`, merged into upstream's single
  override list in `build/deps/{build_deps,deps}.jsonc` and `gen/`).
* The old `server/workerd.c++` patch is dropped: the entrypoint is now the Rust binary (`src/workerd/server/cli/*.rs`).
* `--config=freebsd` = system clang 19 + lld + libc++, plus `--config=no-perfetto` (placed after
  `--config=unix` in `.bazelrc` because `build:unix --config=perfetto` would override it otherwise).
* aarch64: `freebsd-arm64` = `freebsd` + `arm64-release` (`-mcrc`, `kj_crc32_hash`); Rust gets `+crc`.
* Likely first-run problems: the lockfile repin (needs network; cargo-bazel must accept the FreeBSD triples),
  the nightly rustfmt toolchain for aarch64 FreeBSD (repackaged from the system package, only fetched if
  used), V8 15.9 compile errors in the FreeBSD platform patch, and Rust crates needing FreeBSD `libc` fixes.
  Package `bazel9` is 9.2.0 while `.bazelversion` says 9.3.3. Nothing enforces the version, but 9.2.0 rejected
  `--incompatible_require_repo_extension_metadata` from `.bazelrc` (removed in the series); other 9.3-only
  options may still turn up, delete them the same way. `--lockfile_mode=update` is set for `--config=freebsd`
  because the patches change the module graph.
* Observed on the 2 GB VM: the first `bazel` command takes ~2.5 min just to start the server, and module
  resolution (registry downloads) is slow on this network. This is why the VM needs the resize in section 0
  before any real build.
* Verified on macbsd: all packages install; `cargo-bazel` builds; the aarch64 Rust tarballs are produced;
  `setup.sh` passes and writes `build/freebsd-local.bazelrc`; `--config=freebsd-arm64` is accepted by
  `bazel fetch`. Not verified: a completed module resolution, the lockfile repin, any compile.
