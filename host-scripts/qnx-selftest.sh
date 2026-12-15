#!/bin/sh
# Toolchain self-check: assembler, linker, header, LTO, ELF layout, stock-4.4
# plugin isolation, and (with --runtime) QEMU execution across C/C++/Go/Rust.
# Usage: [QNX_IMAGE=...] [QNX_SELFTEST_IMAGE=...] ./qnx-selftest.sh [--runtime]
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=_qnx-image.sh
. "$SCRIPT_DIR/_qnx-image.sh"

IMG="$QNX_IMG_REPO"
if [ -n "${QNX_SELFTEST_IMAGE:-}" ]; then
    IMAGE="$QNX_SELFTEST_IMAGE"
else
    qnx_resolve_image "${QNX_VARIANT:-}" || exit 1
    IMAGE="$QNX_IMG_REF"
fi

echo "== selftest image: $IMAGE =="

docker run --rm --platform=linux/amd64 -v "$ROOT/tests/cxx-audit":/audit:ro "$IMAGE" sh -c '
set -e
B=/opt/qnx650/host/linux/x86/usr/bin
P=$B/arm-unknown-nto-qnx6.5.0eabi
cd /tmp

# 1. Host PATH sanity: gas-compat must NEVER shadow host x86-64 /usr/bin/as.
host_as=$(command -v as)
[ "$host_as" = "/usr/bin/as" ] || { echo "FAIL: plain as on PATH is $host_as (expected /usr/bin/as)" >&2; exit 1; }
echo "ok: host as on PATH is /usr/bin/as"

# 2. VFP multiply-accumulate encoding check (catches gas 2.19 sign-flip bug).
printf ".syntax unified\n.arch armv7-a\n.fpu vfpv3-d16\nvmla.f32 s0,s1,s2\nvmls.f32 s0,s1,s2\nvnmla.f32 s0,s1,s2\nvnmls.f32 s0,s1,s2\n" > v.s
$P-as v.s -o v.o
got=$($P-objdump -d v.o | sed -n "s/.*\t\([vf][a-z0-9.]*\)\t.*/\1/p" | tr "\n" " ")
case "$got" in
    "fmacs fnmacs fnmscs fmscs "|"vmla.f32 vmls.f32 vnmla.f32 vnmls.f32 ") ;;
    *) echo "FAIL: gas mis-encodes VFP mla family: $got" >&2; exit 1 ;;
esac
echo "ok: gas encodes vmla/vmls/vnmla/vnmls correctly ($($P-as --version | head -1))"
echo "ok: ld is $($P-ld --version | head -1)"

# 3. Static and shared libstdc++ must not define recursive math stubs.
L=$($P-g++ -print-file-name=libstdc++.a)
$P-nm -A --defined-only "$L" 2>/dev/null | grep -E " [TW] (ceilf|expf|floorf|powf|sqrtf)$" \
  && { echo "FAIL: libstdc++.a defines libm float functions (math_stubs recurse)" >&2; exit 1; }
echo "ok: libstdc++.a leaves float math to libm"
SO=$($P-g++ -print-file-name=libstdc++.so)
$P-nm -D --defined-only "$SO" 2>/dev/null | grep -E " [TW] (ceilf|expf|floorf|powf|sqrtf)$" \
  && { echo "FAIL: shared libstdc++ defines recursive math stubs" >&2; exit 1; }
echo "ok: shared libstdc++ leaves float math to libm"

# 4. C-header-first C++17 smoke test + real libm symbol references.
$P-g++ -std=c++17 -O2 -c /audit/smoke.cpp -o smoke.o
$P-nm -u smoke.o > smoke.undefined
grep -q " U fminf$" smoke.undefined
grep -q " U roundf$" smoke.undefined
echo "ok: C-header-first C++, math dispatch, mutex and chrono configuration"

# 5. QNX 6.5 ELF layout check (2 PT_LOAD segments, 0x1000 align, no GNU_RELRO).
printf "int main(void){return 0;}\n" > elf.c
$P-gcc -O2 elf.c -o elf.bin
loads=$($P-readelf -l elf.bin | grep -c "^  LOAD ")
[ "$loads" = "2" ] || { echo "FAIL: expected 2 PT_LOAD segments, got $loads" >&2; $P-readelf -l elf.bin >&2; exit 1; }
$P-readelf -l elf.bin | grep -q "GNU_RELRO" && { echo "FAIL: unexpected GNU_RELRO segment for QNX 6.5" >&2; exit 1; }
$P-readelf -l elf.bin | awk "/^  LOAD /{ if (\$NF != \"0x1000\") exit 1 }" \
  || { echo "FAIL: PT_LOAD alignment is not 0x1000" >&2; $P-readelf -l elf.bin >&2; exit 1; }
echo "ok: ELF layout matches QNX 6.5 ldqnx.so.2 (2 PT_LOAD, 4KB align, no RELRO)"

# 6. LTO build + link check (verifies binutils plugin integration).
printf "int helper(int x){return x*3+1;}\n" > lto_a.c
printf "int helper(int); int main(void){return helper(13)==40?0:1;}\n" > lto_b.c
$P-gcc -O2 -flto -c lto_a.c -o lto_a.o
$P-gcc -O2 -flto -c lto_b.c -o lto_b.o
$P-gcc -O2 -flto lto_a.o lto_b.o -o lto_test
echo "ok: -flto compile and link works"

# 7. Isolated C++ .so for stock 4.4 host app (no libstdc++ DT_NEEDED, no leaked symbols).
printf "#include <string>\nextern \"C\" __attribute__((visibility(\"default\"))) int plugin_len(const char* s){ std::string x(s); return (int)x.size(); }\n" > plug.cpp
$P-g++ -std=c++17 -O2 -shared -fPIC -fvisibility=hidden -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL plug.cpp -o plug.so
$P-readelf -d plug.so | grep -q "libstdc++" && { echo "FAIL: isolated plugin depends on libstdc++.so.6" >&2; exit 1; }
leaked=$($P-nm -D --defined-only plug.so | awk "\$2 ~ /^[TVWBDGR]\$/ {print \$3}" | grep -E "^(_ZNSt|_ZSt|__cxa_throw)" || true)
[ -z "$leaked" ] || { echo "FAIL: isolated plugin leaked libstdc++ symbols: $leaked" >&2; exit 1; }
echo "ok: isolated C++17 .so for stock 4.4 host app has 0 leaked symbols"

# 8. ptrdiff_t in both C (cgo-prolog shape) and C++ (<cstddef>).
printf "#include <stdlib.h>\n#include <stddef.h>\nptrdiff_t f(char*a,char*b){return a-b;}\n" > c.c
$P-gcc -O2 -c c.c -o c.o
printf "#include <cstddef>\nstd::ptrdiff_t f(char*a,char*b){return a-b;}\n" > c.cpp
$P-g++ -O2 -c c.cpp -o cpp.o
echo "ok: ptrdiff_t works in both C and C++"

# 9. Driver options cgo / portable build systems pass unconditionally.
echo "int main(void){return 0;}" > o.c
for opt in -pthread -rdynamic; do
    msg=$($P-gcc $opt o.c -o o 2>&1)
    test -f o || { echo "FAIL: driver rejects $opt (cgo needs it)" >&2; exit 1; }
    case "$msg" in
        *unrecognized*) echo "FAIL: driver warns on $opt - Go treats that as an error" >&2; exit 1 ;;
    esac
    rm -f o
done
echo "ok: driver accepts -pthread and -rdynamic silently"

# 10. PR #1 STL -Werror (no -Wignored-attributes on uint*_t), <fenv.h>, C11 <stdatomic.h>, -fstack-protector-strong.
cat > hygiene.cpp <<EOF
#include <cstdint>
#include <fenv.h>
#include <vector>
#include <optional>
int main(){ std::vector<uint8_t> v{1}; std::optional<uint32_t> o=2; return (int)v.size() + (int)*o + (fegetround()>=0?0:1); }
EOF
$P-g++ -std=c++17 -O2 -Wall -Wextra -Werror -fstack-protector-strong -static-libstdc++ -static-libgcc hygiene.cpp -lm -o hygiene
cat > c11at.c <<EOF
#include <stdatomic.h>
#include <stdint.h>
int main(void){ _Atomic uint64_t x = 0; atomic_fetch_add(&x, 1); return (int)(x - 1); }
EOF
$P-gcc -std=c11 -O2 -Wall -Wextra -Werror -fstack-protector-strong c11at.c -o c11at
echo "ok: STL -Werror (PR #1), <fenv.h>, C11 <stdatomic.h>, and -fstack-protector-strong work"

# 11. NEON f32 codegen regression check (vcge/vcle/vcgt/vclt/vneg must emit
#     single hardware NEON instructions even without -ffast-math, never
#     scalarized vcmpe.f32 or vmov.i32+veor)
cat > neonf32.c <<EOF
#include <arm_neon.h>
uint32x2_t f_ge(float32x2_t a, float32x2_t b)  { return vcge_f32(a, b); }
uint32x4_t f_geq(float32x4_t a, float32x4_t b) { return vcgeq_f32(a, b); }
uint32x2_t f_le(float32x2_t a, float32x2_t b)  { return vcle_f32(a, b); }
uint32x4_t f_leq(float32x4_t a, float32x4_t b) { return vcleq_f32(a, b); }
uint32x2_t f_gt(float32x2_t a, float32x2_t b)  { return vcgt_f32(a, b); }
uint32x4_t f_gtq(float32x4_t a, float32x4_t b) { return vcgtq_f32(a, b); }
uint32x2_t f_lt(float32x2_t a, float32x2_t b)  { return vclt_f32(a, b); }
uint32x4_t f_ltq(float32x4_t a, float32x4_t b) { return vcltq_f32(a, b); }
float32x2_t f_neg(float32x2_t a)               { return vneg_f32(a); }
float32x4_t f_negq(float32x4_t a)              { return vnegq_f32(a); }
EOF
$P-gcc -O3 -mfpu=neon -mfloat-abi=softfp -std=c11 -Wall -Wextra -Werror -pedantic -S neonf32.c -o neonf32.s
grep -qE "vcmpe\.f32|veor" neonf32.s && { echo "FAIL: NEON f32 intrinsics scalarized/pessimized without -ffast-math"; cat neonf32.s; exit 1; }
for insn in "vcge\.f32" "vcgt\.f32" "vneg\.f32"; do
    cnt=$(grep -c "$insn" neonf32.s || true)
    [ "$cnt" -ge 2 ] || { echo "FAIL: expected >=2 $insn in neonf32.s, got $cnt"; cat neonf32.s; exit 1; }
done
$P-gcc -O0 -mfpu=neon -mfloat-abi=softfp -mthumb -c neonf32.c -o neonf32_o0.o
$P-gcc -O3 -ffast-math -mfpu=neon -mfloat-abi=softfp -c neonf32.c -o neonf32_fm.o
$P-g++ -O3 -mfpu=neon -mfloat-abi=softfp -std=c++17 -Wall -Wextra -Werror -pedantic -x c++ -c neonf32.c -o neonf32_cxx.o
echo "ok: NEON f32 vcge/vcle/vcgt/vclt/vneg emit hardware vcge/vcgt/vneg.f32 without -ffast-math"
'

if [ "${1:-}" = --runtime ]; then
    WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT

    # A) Full C++ audit in QEMU
    QNX_IMAGE="$IMG" QNX_AUDIT_IMAGE="$IMAGE" QNX_AUDIT_GUEST_VARIANT="$IMAGE" \
        bash "$ROOT/tests/cxx-audit/run.sh"

    # B) LTO binary executed on QNX in QEMU (also validates non-root host UID mode)
    UID_ARGS="-u $(id -u):$(id -g) -e HOME=/tmp"
    docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        cat > /w/a.c <<EOF
int helper(int x) { return x * 3 + 1; }
EOF
        cat > /w/b.c <<EOF
#include <stdio.h>
int helper(int);
int main(void) { int r = helper(13); printf("LTO=%d\n", r); return r == 40 ? 0 : 1; }
EOF
        $P-gcc -O2 -flto -c /w/a.c -o /w/a.o
        $P-gcc -O2 -flto -c /w/b.c -o /w/b.o
        $P-gcc -O2 -flto /w/a.o /w/b.o -o /w/lto-rt
    '
    out=$(QNX_IMAGE="$IMG" bash "$ROOT/tests/qemu-run.sh" "$WORK/lto-rt" "$IMAGE")
    echo "$out" | grep -q "LTO=40" || { echo "FAIL: LTO runtime output: $out" >&2; exit 1; }
    echo "ok: LTO binary executed on QNX in QEMU ($out)"

    # C) Isolated C++17 .so checked with qnx-check-so
    docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        printf "#include <string>\nextern \"C\" __attribute__((visibility(\"default\"))) int plugin_len(const char* s){ std::string x(s); return (int)x.size(); }\n" > /w/plug.cpp
        $P-g++ -std=c++17 -O2 -shared -fPIC -fvisibility=hidden -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL /w/plug.cpp -o /w/plug.so
    '
    ( cd "$WORK" && QNX_IMAGE="$IMG" QNX_VARIANT="$IMAGE" bash "$ROOT/host-scripts/qnx-check-so" plug.so )

    # D) Go pure + cgo runtime checks in QEMU (if Go is present in image)
    if docker run --rm --platform=linux/amd64 "$IMAGE" sh -c 'command -v go >/dev/null 2>&1'; then
        docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" sh -ec '
            mkdir -p /w/goproj /w/gocache /w/gopath
            export GOCACHE=/w/gocache GOPATH=/w/gopath
            cd /w/goproj
            printf "module qnxsmoke\ngo 1.26\n" > go.mod
            cat > main.go <<EOF
package main
import "fmt"
func main() { fmt.Println("GO-PURE=OK") }
EOF
            GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build -o /w/go-pure .
            cat > main.go <<EOF
package main
/*
int c_add(int a, int b) { return a + b; }
*/
import "C"
import "fmt"
func main() { fmt.Printf("GO-CGO=%d\n", int(C.c_add(19, 23))) }
EOF
            GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=1 CC=arm-unknown-nto-qnx6.5.0eabi-gcc \
                go build -ldflags "-linkmode=external -extld=arm-unknown-nto-qnx6.5.0eabi-gcc" -o /w/go-cgo .
        '
        out=$(QNX_IMAGE="$IMG" bash "$ROOT/tests/qemu-run.sh" "$WORK/go-pure" "$IMAGE")
        echo "$out" | grep -q "GO-PURE=OK" || { echo "FAIL: Go pure output: $out" >&2; exit 1; }
        echo "ok: Go pure binary executed on QNX in QEMU ($out)"
        out=$(QNX_IMAGE="$IMG" bash "$ROOT/tests/qemu-run.sh" "$WORK/go-cgo" "$IMAGE")
        echo "$out" | grep -q "GO-CGO=42" || { echo "FAIL: Go cgo output: $out" >&2; exit 1; }
        echo "ok: Go cgo binary executed on QNX in QEMU ($out)"
    else
        echo "skip: Go runtime test (go not in $IMAGE)"
    fi

    # E) Rust full-std runtime checks in QEMU with fresh CARGO_HOME (stdhello + stdtest)
    if docker run --rm --platform=linux/amd64 "$IMAGE" sh -c 'command -v qnx-cargo >/dev/null 2>&1'; then
        docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" sh -ec '
            cp -R /opt/rust/tests/stdhello /w/stdhello
            cp -R /opt/rust/tests/stdtest  /w/stdtest
            rm -rf /w/stdhello/target /w/stdtest/target /w/fresh-cargo
            mkdir -p /w/fresh-cargo
            cd /w/stdhello && CARGO_HOME=/w/fresh-cargo qnx-cargo build
            cp /w/stdhello/target/armv7-unknown-nto-qnx650/release/stdhello /w/rust-stdhello
            cd /w/stdtest  && CARGO_HOME=/w/fresh-cargo qnx-cargo build
            cp /w/stdtest/target/armv7-unknown-nto-qnx650/release/stdtest   /w/rust-stdtest
        '
        out=$(QNX_IMAGE="$IMG" bash "$ROOT/tests/qemu-run.sh" "$WORK/rust-stdhello" "$IMAGE")
        echo "$out" | grep -q "std boot" || { echo "FAIL: Rust stdhello output: $out" >&2; exit 1; }
        echo "ok: Rust stdhello (fresh CARGO_HOME + direct rustlib libc path) executed on QNX in QEMU"
        out=$(QNX_IMAGE="$IMG" QNX_QEMU_SH=1 QNX_QEMU_RANDOM=1 bash "$ROOT/tests/qemu-run.sh" "$WORK/rust-stdtest" "$IMAGE")
        echo "ok: Rust stdtest (threads/TLS/Mutex/fs/Instant/Command) executed on QNX in QEMU"
    else
        echo "skip: Rust runtime test (qnx-cargo not in $IMAGE)"
    fi
elif [ -n "${1:-}" ]; then
    echo "usage: $0 [--runtime]" >&2
    exit 2
fi
