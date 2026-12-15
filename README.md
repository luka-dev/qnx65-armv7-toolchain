# qnx65-armv7-toolchain

**Self-contained Docker cross-toolchains for QNX Neutrino 6.5.0 `armle-v7` (C23/C++23, C11/C++17, Go 1.27.5, and Rust `build-std`) — no QNX VM, no external SDP install.**

Everything is built from pinned, SHA-256-verified upstream sources on **Debian 13 (`trixie-slim`)** with full **GNU binutils 2.47** (LTO plugin autoloading, DWARF 4/5, QNX 6.5 4 KB `armnto` linker scripts) and tested on **real QNX 6.5.0 `procnto-smp` under QEMU**.

| Tag | Contents | Binutils | C / C++ | LTO | Go | Rust | Size |
|---|---|---|---|---|---|---|---|
| `:latest` | **GCC 15.3.0 + Go 1.27.5 + Rust** | **2.47** | ✅ C23 / C++23 | ✅ | ✅ 1.27.5 | ✅ `nightly-2026-12-15` | ~2.67 GB |
| `:15` | GCC 15.3.0 only | **2.47** | ✅ C23 / C++23 | ✅ | — | — | ~1.34 GB |
| `:go` | GCC 15.3.0 + Go 1.27.5 | **2.47** | ✅ C23 / C++23 | ✅ | ✅ 1.27.5 | — | ~1.70 GB |
| `:rust` | GCC 15.3.0 + Rust (`build-std`) | **2.47** | ✅ C23 / C++23 | ✅ | — | ✅ `nightly-2026-12-15` | ~2.31 GB |
| `:8.5` | GCC 8.5.0 compat (C11 / C++17) | **2.47** | ✅ C11 / C++17 | ✅ | — | — | ~1.21 GB |
| `:qemu` | `qemu-system-arm` test runner | — | — | — | — | — | ~311 MB |

- Use **`:latest`** (or lean `:15`, `:go`, `:rust`) for all modern development (C23/C++23, Go, Rust, ThinLTO/LTO).
- Use **`:8.5`** for older C/C++17 codebases (legacy K&R/C99/C++17 ports, RetroArch cores, older emulators).
- Stock GCC 4.4.2 is reference-only (`tests/reference/`); legacy GCC 4.9.4 remains archived in `gcc/4.9/`.
- Every ✅ above means **compiled and executed on QNX 6.5 under QEMU**, not just built — see [Testing](#testing).

---

## Table of contents

- [Quick start](#quick-start)
- [Target ABI & stock QNX 6.5 coexistence](#target-abi--stock-qnx-65-coexistence)
- [Usage per language](#usage-per-language)
  - [C / C++](#c--c)
  - [Go 1.27.5](#go-1275)
  - [Rust (`nightly-2026-12-15`)](#rust-nightly-2026-12-15)
- [Cross-building real software & QNX images](#cross-building-real-software--qnx-images)
- [Testing](#testing)
- [Build architecture & reproducibility](#build-architecture--reproducibility)
- [Repository layout](#repository-layout)
- [Upgrading components](#upgrading-components)
- [Platform notes & troubleshooting](#platform-notes--troubleshooting)

---

## Quick start

```sh
# 1. Build images (network required; all upstream tarballs are SHA-256 verified)
./host-scripts/qnx-run.sh build            # :latest (GCC 15.3 + Go 1.27.5 + Rust)
./host-scripts/qnx-run.sh build 15         # :15     (GCC 15.3 only)
./host-scripts/qnx-run.sh build 8.5        # :8.5    (GCC 8.5 compat only)
./host-scripts/qnx-run.sh build go         # :go     (GCC 15.3 + Go 1.27.5)
./host-scripts/qnx-run.sh build rust       # :rust   (GCC 15.3 + Rust nightly)
./host-scripts/qnx-run.sh build qemu       # :qemu   (standalone QEMU runner)

# 2. C++23 (self-contained binary for a stock QNX 6.5 device)
./host-scripts/qnx-run.sh arm-unknown-nto-qnx6.5.0eabi-g++ \
    -std=c++23 -O2 -flto -static-libstdc++ -static-libgcc hello.cpp -o hello

# 3. C++17 with GCC 8.5 compat (-V8.5 or QNX_VARIANT=8.5)
./host-scripts/qnx-run.sh -V8.5 arm-unknown-nto-qnx6.5.0eabi-g++ \
    -std=c++17 -O2 -static-libstdc++ -static-libgcc legacy.cpp -o legacy

# 4. Go 1.27.5 (pure Go)
./host-scripts/qnx-run.sh sh -c \
    'GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build -o hello ./...'

# 5. Rust (full std via build-std / qnx-cargo)
./host-scripts/qnx-run.sh build-std path/to/crate
./host-scripts/qnx-run.sh qnx-cargo build --release -p mycrate

# 6. Interactive shell inside the container (mounts $PWD -> /src)
./host-scripts/qnx-run.sh
```

Verify any emitted binary:

```sh
file hello
# ELF 32-bit LSB executable, ARM, EABI5 version 1 (SYSV), dynamically linked,
# interpreter /usr/lib/ldqnx.so.2
```

All `host-scripts/*` respect:
- `QNX_IMAGE` (default `qnx65-armv7-toolchain`) — build/test under an alternate repo name without overwriting active images.
- `QNX_VARIANT` (or `-V<tag>` on `qnx-run.sh`, default `latest`) — select tag (`latest`, `15`, `go`, `rust`, `8.5`).
- `QNX_HOST_UID=1` — run the container as your host `uid:gid` so output files are not root-owned.

---

## Target ABI & stock QNX 6.5 coexistence

Ground truth verified against QNX 6.5.0 SDP and real hardware (MHI2Q / NBT Evo):

| Property | Value |
|---|---|
| Target triplet | `arm-unknown-nto-qnx6.5.0eabi` |
| CPU / ABI | ARMv7-A, **EABI5**, **softfp** (base PCS — no `Tag_ABI_VFP_args`), int-sized enums |
| Default codegen | `-march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=softfp -mlittle-endian -mno-unaligned-access` |
| Dynamic linker | `/usr/lib/ldqnx.so.2` |
| Linker emulation | `armnto` (binutils 2.47: 2×`PT_LOAD`, 4 KB pages, `norelro`, `sysv` hash, `_btext`, `.ARM.exidx`) |
| Sysroot | `$QNX_TARGET = /opt/qnx650/target/qnx6`, target libs in `armle-v7/{lib,usr/lib}` |
| Stock on-device runtime | `libc.so.3`, `libm.so.2`, `libsocket.so.3`, **`libstdc++.so.6.0.13`** (GCC 4.4 ABI) |

### Deploying C++ on a stock QNX 6.5 device

**Plain C binaries** link directly against `libc.so.3` (and pull static-only `libc.a` functions automatically) with zero extra runtime dependencies.

**C++ binaries** cannot link directly against the device's 2010 `libstdc++.so.6.0.13` (GCC 4.4 pre-C++11 ABI). Choose one of three verified deployment patterns:

1. **Standalone executable (recommended for live devices):**
   ```sh
   arm-unknown-nto-qnx6.5.0eabi-g++ -std=c++23 -O2 -static-libstdc++ -static-libgcc app.cpp -o app
   ```
2. **Isolated `dlopen()` / `LD_PRELOAD` C++ plugin inside a stock 4.4 C++ host process:**
   Expose a pure `extern "C"` API and hide **all** internal C++ symbols with a linker version script (`-fvisibility=hidden` alone is **not** enough because libstdc++ marks inline templates default-visible):
   ```sh
   # exports.map:
   #   { global: my_plugin_*; local: *; };
   arm-unknown-nto-qnx6.5.0eabi-g++ -std=c++23 -O2 -shared -fPIC \
       -fvisibility=hidden -fvisibility-inlines-hidden \
       -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL \
       -Wl,-z,nodelete -Wl,--version-script=exports.map \
       plugin.cpp -o plugin.so

   # Verify zero DT_NEEDED libstdc++ and zero leaked C++ ABI symbols:
   ./host-scripts/qnx-check-so plugin.so
   ```
   > **QNX 6.5 `ldqnx.so.2` rule:** do not `dlclose()` a plugin with statically linked `libstdc++` (or link `-Wl,-z,nodelete`), because `ldqnx.so.2` does not run `__cxa_atexit` handlers before unmapping the `.so`. Plain C plugins (`dlopen` → `dlclose` → `dlopen`, e.g. RetroArch cores) and C++ plugins sharing one dynamic `libstdc++.so.6` unload cleanly.
3. **Ship the toolchain's `libstdc++.so.6`** (v6.0.34 in `:15`, v6.0.25 in `:8.5`, under `host/linux/x86/usr/arm-unknown-nto-qnx6.5.0eabi/lib/`) in your IFS/image — strip it (~2 MB). It is a backward-compatible superset of `6.0.13`, retaining old `GLIBCXX_3.4.*` versions.

---

## Usage per language

### C / C++

Invoke `arm-unknown-nto-qnx6.5.0eabi-{gcc,g++}` directly — the driver already sets all QNX defines (`__QNXNTO__`, `__QNX__`, `_QNX_SOURCE`, `__ARM__`), sysroot, CRT, and linker flags.

```sh
# Modern C23 / C++23 with LTO (:latest, :15)
arm-unknown-nto-qnx6.5.0eabi-gcc -std=c23 -O2 -flto app.c -o app
arm-unknown-nto-qnx6.5.0eabi-g++ -std=c++23 -O2 -flto -static-libstdc++ -static-libgcc app.cpp -o app

# ARM NEON (softfp calling convention preserved for QNX 6.5 ABI compatibility)
arm-unknown-nto-qnx6.5.0eabi-g++ -std=c++23 -O3 -mfpu=neon app.cpp -o app

# Stack smashing protection works out of the box (cross/qnx_ssp.c -> libssp.a + libgcc.a)
arm-unknown-nto-qnx6.5.0eabi-gcc -O2 -fstack-protector-strong app.c -o app

# GCC 8.5 compat (:8.5) — note std::filesystem needs -lstdc++fs on GCC 8
arm-unknown-nto-qnx6.5.0eabi-g++ -std=c++17 -O2 app.cpp -o app -lstdc++fs
```

Built-in toolchain quality-of-life fixes (active in both `:15` and `:8.5`):
- **Static-only `libc.a` fallback (`-l:libc.a`):** 113 QNX functions absent from `libc.so.3` (`regcomp`/`regexec`, `glob`, `scandir`, `wordexp`, ...) link automatically on demand with zero overhead when unused.
- **LTO static archives with plain `ar`/`ranlib`/`nm`:** `liblto_plugin.so` is symlinked into `bfd-plugins/`, so CMake, Meson, Autotools, FFmpeg, and RetroArch Makefiles using `-flto` work transparently without switching to `gcc-ar`.
- **Clean `-Wall -Wextra -Werror` on STL templates (PR #1):** redundant `__attribute__((__aligned__(N)))` on fixed-width typedefs in `sys/compiler_gnu.h` is stripped (ABI-identical on `armle-v7`), eliminating `-Wignored-attributes` on `std::vector<uint8_t>`, `std::optional<uint32_t>`, `std::atomic<uint64_t>`, etc., and `wchar_t` C typedefs are guarded with `!defined(__cplusplus)`.
- **Strict alignment default (`-mno-unaligned-access`):** matches QNX 6.5 `SCTLR.A=1` hardware alignment traps (override with `-munaligned-access` if targeting a core with `SCTLR.A=0`).
- **Full C99 `<fenv.h>`/`<cfenv>`** and **C11 `<stdatomic.h>`** on both `:15` and `:8.5`.
- **`qcc` shim (`tools/qcc/bin/qcc`):** translates `qcc` invocations (`-V`, `-Wc,`, `-a` librarian, `@response-files`, `-bootstrap`, C/C++ detection) for `mkifs` and QNX Makefiles. Stock binutils 2.19 tools remain installed alongside as `*-2.19`.

### Go 1.27.5

Clean patch-based **`GOOS=qnx GOARCH=arm`** port (`go-port/`) built against upstream `go1.27.5.src.tar.gz`. Uses the libc-call model (`libc.so.3`, plus `libsocket.so.3` when `CGO_ENABLED=1`). `GOTOOLCHAIN=local` is set in the image.

```sh
# Pure Go (internal linker, DT_NEEDED: libc.so.3)
GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build -o app ./cmd/app

# CGO / external linker (DT_NEEDED: libc.so.3 + libsocket.so.3)
CGO_ENABLED=1 CC=arm-unknown-nto-qnx6.5.0eabi-gcc \
  GOOS=qnx GOARCH=arm GOARM=7 \
  go build -ldflags '-linkmode=external -extld=arm-unknown-nto-qnx6.5.0eabi-gcc' -o app ./cmd/app

# Build entire Go stdlib (both pure and cgo)
GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build std
CGO_ENABLED=1 CC=arm-unknown-nto-qnx6.5.0eabi-gcc GOOS=qnx GOARCH=arm GOARM=7 go build std

# Cross-compile Go unit tests into a runnable QNX ARM ELF binary
GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go test -c -o pkg.test ./mypkg
```

### Rust (`nightly-2026-12-15`)

Full `std` (`rustc 1.102.0-nightly`, `libc-0.2.191`) for custom target `rust/armv7-unknown-nto-qnx650.json` (`+strict-align`, `softfp`, `panic = abort`), linked via `/opt/rust/qnx-cc` + QNX GCC 15.

```sh
# One-command release build
build-std path/to/crate
# -> path/to/crate/target/armv7-unknown-nto-qnx650/release/<crate>

# Full Cargo plumbing on PATH (workspace members, --debug, --release, ThinLTO, check, metadata)
qnx-cargo build --release -p mycrate --manifest-path /src/Cargo.toml
qnx-cargo build --debug   -p mycrate
```

- `build-std` resolves `libc` directly from `/opt/rust/libc-qnx65` (wired into rustlib's `library/*/Cargo.toml`) and `/opt/cargo/registry` is pre-warmed with the `build-std` dependencies during image build — so crates without a direct `libc` dependency build with zero `[patch.crates-io]` warnings, untouched `Cargo.lock`, and full `--locked` / `--frozen` / `--offline` / read-only `/src:ro` support.
- Crates that **do** depend on crates.io `libc` (directly or transitively) are detected automatically by `qnx-cargo` (`[patch.crates-io]` when unlocked/writable; in-place registry patching when `--locked`/`--frozen` or `/src:ro`; override via `QNX_CARGO_PATCH_LIBC=0|1`).
- Validated in QEMU: threads + `thread_local!` + `RwLock`/`Condvar`/`mpsc`, `fs` (including 32-bit `mtime`), `env::current_exe()`, `std::process::Command` + stdout pipes, TCP/UDP networking (`io-pkt-v4`), `--debug` & `--release` ThinLTO, C FFI via `build.rs`, and `staticlib` called from C hosts (link C host with `-Wl,--gc-sections /opt/rust/shim/libqnxunwind.a -lsocket -lm`).
- `panic=abort` only (QNX 6.5 lacks `dl_iterate_phdr`).

---

## Cross-building real software & QNX images

Ready-made cross files live in `/opt/qnx-cross/` (`cmake` 3.31, `meson` 1.7, `ninja`, `pkg-config`, and QNX 6.6 backported `mkifs`/`dumpifs`/`mkqnx6fsimg`/`mkfatfsimg`/`mkefs`/`rpcgen` are all installed in the image):

| System / Tool | In-image file | Host wrapper (`host-scripts/`) |
|---|---|---|
| Autotools | `/opt/qnx-cross/config.site` | `qnx-configure` |
| CMake + Ninja | `/opt/qnx-cross/qnx-armv7.cmake` | `qnx-cmake` |
| Meson + Ninja | `/opt/qnx-cross/qnx-armv7.ini` | `qnx-meson` |
| IFS boot image | `mkifs` / `dumpifs` | `qnx-mkifs.sh` |
| Power-Safe qnx6fs / FAT | `mkqnx6fsimg` / `mkfatfsimg` | `qnx-mkqnx6fs.sh` |
| `.so` / ABI audit | `readelf` / `nm` | `qnx-check-so [--stock44]` |

```sh
./host-scripts/qnx-cmake -G Ninja -S . -B build && ./host-scripts/qnx-cmake --build build
./host-scripts/qnx-meson setup build && ./host-scripts/qnx-meson compile -C build
./host-scripts/qnx-configure --disable-shared && make
./host-scripts/qnx-mkifs.sh boot.build ifs.bin
./host-scripts/qnx-mkqnx6fs.sh rootfs.build rootfs.qnx6
./host-scripts/qnx-check-so myplugin.so
```

---

## Testing

All runtime tests execute on **real QNX 6.5.0 (`procnto-smp`, `ldqnx.so.2`, `libc.so.3`, `io-pkt-v4`, `pipe`, `random`)** under `qemu-system-arm -M virt -cpu cortex-a15`. If `qemu-system-arm` is not installed on your host, `tests/qemu-run.sh` and batch runners automatically fall back to the `:qemu` Docker image (~4–5s per boot via event-driven serial driving).

### Unified runner

```sh
tests/run-all.sh quick    # (~45s) selftest --runtime (:latest, :8.5) + VFP MLA A/B
tests/run-all.sh full     # (~4m)  + platform-audit (12 groups) + emulator-audit (7 groups) + Go stdlib (20 pkgs)
tests/run-all.sh heavy    # (~15m) + NEON advsimd-intrinsics + c-torture (1507) + runtime (QEMU) + libstdc++ (7198) + asm-ab
```

Run a single binary on QNX 6.5 under QEMU:

```sh
tests/qemu-run.sh ./my_arm_binary [variant]
# Optional env: QNX_QEMU_EXTRA="libfoo.so helper", QNX_QEMU_PRELOAD=/proc/boot/hook.so,
#               QNX_QEMU_ARGS="--flag", QNX_QEMU_NET=1, QNX_QEMU_PIPE=1, QNX_QEMU_SH=1, QNX_QEMU_RANDOM=1
```

### Verified results (all active baselines in `tests/baseline/`)

| Suite | `:8.5` (GCC 8.5.0) | `:15` / `:latest` (GCC 15.3.0 + Go 1.27.5 + Rust) |
|---|---|---|
| **[platform-audit.sh](tests/platform-audit.sh)** (12 groups in QEMU: Sysroot×STL `-Werror`, Thumb-2+throw+SSP+LTO, NEON+`<fenv.h>`+`SCTLR.A=1`, 4-thread lock-free atomics, EHABI+TLS dtors+GD TLS, `dlopen`+`LD_PRELOAD` alongside stock `6.0.13`+DWARF/`addr2line`, QNX IPC/Pulses/Timers/`posix_spawn`/`pipe`/`shm_open`/`sigsetjmp`/`AF_UNIX`/TCP/JIT, Autotools/CMake/Meson/`qcc`/`mkxfs`, Go HTTPS/TLS+`os/exec`+cgo callbacks, Rust `--debug`/ThinLTO/FFI/`staticlib`) | **8/8 PASS** (0 fail) | **12/12 PASS** (0 fail) |
| **[emulator-audit.sh](tests/emulator-audit.sh)** (7 groups in QEMU: RetroArch `dlopen`/`dlclose`/reload + `-rdynamic`, Dynarec SMC+W^X+64 MB `mmap`+fastmem `SIGSEGV`/`ucontext_t`, hand-written NEON `.S`+blitter, `libco` coroutines preserving VFP `d8-d15`, audio `CLOCK_MONOTONIC` condvar+4 MB stack+SPSC ring, QNX SDK link `EGL/GLES2/asound/img/curl/ssl/z`+`zlib`+64-bit ROM I/O+`-fno-exceptions -fno-rtti`, LTO plain `ar` via `bfd-plugins`) | **7/7 PASS** (0 fail) | **7/7 PASS** (0 fail) |
| **[go-stdlib-test.sh](tests/go-stdlib-test.sh)** (20 upstream Go 1.27.5 stdlib test suites via `go test -c` in QEMU) | — | **20/20 PASS** (0 fail) |
| **[neon-torture.sh](tests/neon-torture.sh)** (GCC `advsimd-intrinsics` ARMv7 NEON execution suite in QEMU) | **83/83 ok**, **0 wrong**, 0 crash | **83/83 ok**, **0 wrong**, 0 crash |
| **[c-torture.sh](tests/c-torture.sh)** (1 507 GCC C torture tests, compile+link) | **1500/1507** | **1498/1507** (`-std=gnu17 -fpermissive`) |
| **[runtime.sh](tests/runtime.sh)** (`c-torture` **executed** on QNX in QEMU) | **1483 ok**, **0 wrong**, 17 crash | **1481 ok**, **0 wrong**, 17 crash |
| **[libstdcxx.sh](tests/libstdcxx.sh)** (7 198 C++ positive / 249 negative tests) | **7038/7198** (neg 245/249) | **6871/7198** (neg 244/249) |
| **[qnx-selftest.sh](host-scripts/qnx-selftest.sh) `--runtime`** (300/300 C++11 headers, 168/168 math, runtime-raw/shared/init, clock, LTO, C++23, Go, Rust) | **PASS** | **PASS** |
| **[vfp-runtime.sh](tests/vfp-runtime.sh)** (`gas 2.47` vs stock `gas 2.19` VFP MLA sign bug in QEMU) | **PASS** | **PASS** |
| **[asm-ab.sh](tests/asm-ab.sh)** (626 binutils ARM tests, `gas 2.47` vs `2.19`) | **0 regressions** | **0 regressions** (14 `2.19` bugs caught) |

*(The 17 `runtime.sh` crashes on both compilers are known QNX platform limits: nested-function trampolines on QNX's non-executable stack, `eeprof-1` profiling runtime, and `frame-address`.)*

---

## Build architecture & reproducibility

One multi-stage [`Dockerfile`](Dockerfile) (also wired in [`docker-bake.hcl`](docker-bake.hcl)):

```
debian:trixie-slim (digest-pinned) + sdp/  -->  qnx-sdp
  |-- binutils-build (GNU binutils 2.47)   -->  qnx-binutils
  |     |-- gcc-15-build (GCC 15.3.0)      -->  base-15 --> base-env (:15)
  |     |                                                     |-- with-go   (:go)
  |     |                                                     |-- with-rust (:rust)
  |     |                                                     `-- full      (:latest = 15 + Go + Rust)
  |     `-- gcc-8.5-build (GCC 8.5.0)      -->  base-8.5 -> env-8.5 (:8.5)
  |-- go-build (go-port/ -> Go 1.27.5) ------------------------+
  `-- rust-build (nightly-2026-12-15 + libc-0.2.191) ----------+

qemu-runner (:qemu — debian:trixie-slim + qemu-system-arm + ipxe-qemu + python3)
```

Every upstream input is pinned by digest or SHA-256:
- **Base OS:** `debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0`
- **GNU binutils 2.47:** `BINUTILS_SHA256=154ab23b60070e8f27013c22977f1129425d67d1e8acd6e13010e617811e4cff`
- **GCC 15.3.0:** `GCC15_SHA256=fa59c1beef8995f27c4d71c1df227587189315d3e6faff1bb4306e61b0c530eb`
- **GCC 8.5.0:** `GCC_SHA256=d308841a511bb830a6100397b0042db24ce11f642dab6ea6ee44842e5325ed50`
- **Go 1.27.5:** `GO_SRC_SHA256=72b8bac669666b1a72706f0703babf8936f316183afd4cdc479adb2a59b34779` + `GO_BOOTSTRAP_SHA256=174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91`
- **Rust:** `RUST_NIGHTLY=nightly-2026-12-15` (`rust/rust-toolchain.toml`) + `libc-0.2.191` (`RUST_LIBC_SHA256=65cd87c9a6d60536580b916ad985726104730a5151c99845f2490428ef91240a`)

Stage builds without touching existing production tags:

```sh
QNX_IMAGE=qnx65-armv7-toolchain-next ./host-scripts/qnx-run.sh build latest
```

---

## Repository layout

```
Dockerfile            multi-stage build for :latest, :15, :go, :rust, :8.5, :qemu
docker-bake.hcl       declarative multi-target buildx bake config
entrypoint.sh         prepends /opt/tools/*/bin (excluding gas-compat) to PATH
sdp/                  QNX 6.5.0 armle-v7 sysroot + QNX host tools (mkxfs backported from 6.6)
binutils/             full GNU binutils 2.47 build + QNX 6.5 armnto fixes (4 KB, _btext, .ARM.exidx)
gcc/
  15/                 GCC 15.3.0 recipe & QNX 6.5 port (C23/C++23/LTO)
  build.sh, port/     GCC 8.5.0 compat recipe & QNX 6.5 port (C11/C++17/LTO)
  4.9/                archived GCC 4.9.4 recipe
go-port/              Go 1.27.5 QNX port (32 overlay files + ~35 KB qnx.patch + build.sh)
rust/                 Rust nightly-2026-12-15 port (target JSON, in-place libc/std patches, qnx-cargo, qnx-cc, shim)
cross/                CMake/Meson/Autotools cross files, patch-sysroot.sh (PR #1 + bfd-plugins), qnx_ssp.c
tools/                qcc-to-gcc shim (used by mkifs and QNX Makefiles)
host-scripts/         host wrappers (qnx-run.sh, qnx-selftest.sh, qnx-cmake/meson/configure, qnx-mkifs/mkqnx6fs, qnx-check-so)
tests/                run-all.sh, platform-audit.sh, emulator-audit.sh, go-stdlib-test.sh, neon-torture.sh,
                      c-torture.sh, runtime.sh, libstdcxx.sh, asm-ab.sh, vfp-runtime.sh, qemu-run.sh, baseline/
```

---

## Upgrading components

- **Go:** bump `GO_VER`, `GO_SRC_SHA256`, `GO_BOOTSTRAP_SHA256` in `Dockerfile` (and defaults in `go-port/build.sh`), check `patch --dry-run -p1 --fuzz=0 < go-port/patches/qnx.patch` against the new upstream tarball, and rebuild `:go`/`:latest`.
- **Rust:** bump `RUST_NIGHTLY` in `Dockerfile` + `rust/rust-toolchain.toml` and `RUST_LIBC_VER`/`RUST_LIBC_SHA256` in `Dockerfile`. `rust/port/apply_std_port.sh` patches `libc` and `std` in-place rather than replacing full upstream files.
- **GCC / binutils:** update version + SHA-256 in `Dockerfile` and adjust `gcc/15/port/` (or `gcc/port/` or `binutils/build.sh`), then verify with `tests/run-all.sh full`.

---

## Platform notes & troubleshooting

- **No PIE (`-pie`) executables on QNX 6.5:** QNX 6.5 ships non-PIC `crt1.o` only (no `Scrt1.o` and no `ET_DYN` executable support — PIE was added in QNX 7.0). Do not link executables with `-pie`; `-fPIC` shared libraries and `-fstack-protector-strong` work normally.
- **`dlopen()` / `LD_PRELOAD` C++ `.so` crashes at exit or is silently ignored:** link with `-fvisibility=hidden -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL -Wl,-z,nodelete -Wl,--version-script=exports.map` and check with `./host-scripts/qnx-check-so mod.so`. Do not `dlclose()` static-`libstdc++` `.so`s on QNX 6.5.
- **ARMv7 NEON performance (`:15` / `:latest`):** GCC 15's `arm_neon.h` is patched in-image (`cross/patch-sysroot.sh`) so `vcge`/`vcle`/`vcgt`/`vclt`/`vneg` (`_f32`/`q_f32`) emit single hardware NEON instructions even without `-ffast-math` (instead of scalarizing to VFP/stack or `vmov.i32`+`veor`). For register-heavy ARMv7 NEON DSP kernels, adding `-fno-schedule-insns` (and optionally `-funroll-loops`) avoids pre-RA Q-register spills on both GCC 15 and GCC 8.5.
- **Strict alignment (`SCTLR.A=1`):** QNX 6.5 traps unaligned `ldr`/`str`. Both GCC (`-mno-unaligned-access`) and Rust (`+strict-align`) default to strict alignment. Raw unaligned pointer casts (`*(uint32_t*)(p+1)`) are still UB — use `memcpy` or `__attribute__((packed))`.
- **CGO binary fails with `Could not load library libsocket.so.3`:** ensure `libsocket.so.3` from the sysroot is present on the target device.
- **Rust `.json` target spec error:** always invoke via `build-std` or `qnx-cargo`, which pass `-Z json-target-spec` and `-Z build-std=std,panic_abort` automatically.
- **Known header edge case:** QNX's `<xtgmath.h>` can collide with GNU `<complex>` if user code defines custom `arg`/`conj`/`pow` functions alongside `using namespace std;`; ordinary `<complex>` works cleanly.
