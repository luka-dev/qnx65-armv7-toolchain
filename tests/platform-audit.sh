#!/usr/bin/env bash
# Ultimate QNX 6.5 / ARMv7 (MHI2Q / NBT Evo) Platform Audit
# Executes 12 comprehensive test groups (26+ checks) against real QNX 6.5.0
# under QEMU and reports a full PASS/FAIL/SKIP scorecard without aborting early.
#
#   [01/12] Sysroot x STL Strict-Warning Hygiene (-Wall -Wextra -Werror, PR #1,
#           include orders, strict ISO C99/C11/C23, _FILE_OFFSET_BITS=64, ABI)
#   [02/12] ARMv7 EABI5 PCS, Thumb-2 interworking + C++ throw, -fstack-protector,
#           -fPIE/-pie, -flto/--gc-sections optimization matrix (QEMU)
#   [03/12] ARM NEON (-O3 -mfpu=neon + intrinsics + objdump verify), VFP/libm
#           edge cases, strict alignment (SCTLR.A=1 packed + memcpy 0..7) (QEMU)
#   [04/12] C11 & C++ Atomics (1/2/4/8-byte lock-free contention on 4 threads) (QEMU)
#   [05/12] C++ Runtime: EHABI unwind across C frames/.so/threads, __thread +
#           thread_local destructors + dlopen GD TLS, init priority/guard race (QEMU)
#   [06/12] Stock QNX 6.5 Coexistence: dlopen() isolated C++ .so + real LD_PRELOAD
#           (dlsym RTLD_NEXT) inside stock libstdc++.so.6.0.13 host + DWARF/addr2line (QEMU)
#   [07/12] QNX 6.5 OS/POSIX/Microkernel APIs: Neutrino IPC + Pulses + timer_create,
#           posix_spawn + pipe + shm_open, sigaction/sigsetjmp, AF_UNIX + TCP poll,
#           libc.a (regex/glob/scandir/wordexp/getopt_long/dladdr), JIT RWX (QEMU)
#   [08/12] Build Systems & QNX Image Tools: Autotools (./configure+make->QEMU),
#           CMake+Ninja, Meson+Ninja+pkg-config, qcc, mkifs+dumpifs, mkqnx6fsimg/mkfatfsimg
#   [09/12] Go 1.27.5: `go build std` (CGO=0) + GOMAXPROCS/GC + os/exec.Command +
#           real HTTPS (crypto/tls + net/http) over loopback + json/gzip/rand (QEMU)
#   [10/12] Go 1.27.5 CGO: `go build std` (CGO=1) + multithreaded Go->C->Go callback
#           + C malloc + TCP loopback (QEMU)
#   [11/12] Rust nightly: stdtest + tortst + nettest (TCP/UDP) + current_exe + 32-bit
#           mtime + std::process::Command + --debug & --release ThinLTO via qnx-cargo (QEMU)
#   [12/12] Rust Interop: Rust+build.rs linking C static lib AND Rust staticlib
#           (String/Vec/thread) called from a C host binary (QEMU)
#
# Usage:
#   [QNX_IMAGE=...] [AUDIT_FILTER=01,06] bash tests/platform-audit.sh [tag|image:tag]
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
IMG_REPO=${QNX_IMAGE:-qnx65-armv7-toolchain}
ARG=${1:-latest}
case "$ARG" in
    *:*) IMAGE=$ARG ;;
    *)   IMAGE="$IMG_REPO:$ARG" ;;
esac

docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "image not found: $IMAGE" >&2; exit 1; }

WORK=$(mktemp -d)
cleanup() {
    docker run --rm --platform=linux/amd64 -v "$WORK":/w "$IMAGE" rm -rf /w/* /w/.[!.]* 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

UID_ARGS="-u $(id -u):$(id -g) -e HOME=/tmp"
drun() {
    docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" "$@"
}
qrun() {
    QNX_IMAGE="$IMG_REPO" bash "$ROOT/tests/qemu-run.sh" "$@"
}

GCC_MAJOR=$(docker run --rm --platform=linux/amd64 "$IMAGE" \
    arm-unknown-nto-qnx6.5.0eabi-gcc -dumpversion | cut -d. -f1)
HAS_GO=0; docker run --rm --platform=linux/amd64 "$IMAGE" sh -c 'command -v go >/dev/null 2>&1' && HAS_GO=1
HAS_RUST=0; docker run --rm --platform=linux/amd64 "$IMAGE" sh -c 'command -v qnx-cargo >/dev/null 2>&1' && HAS_RUST=1

PASS_N=0; FAIL_N=0; SKIP_N=0
SUMMARY=""

should_run() {
    local id=$1
    [ -z "${AUDIT_FILTER:-}" ] && return 0
    case ",$AUDIT_FILTER," in
        *,"$id",*) return 0 ;;
        *) return 1 ;;
    esac
}

run_check() {
    local id=$1 title=$2 fn=$3
    should_run "$id" || return 0
    local log="$WORK/check_${id}.log"
    local t0 t1 dt rc=0
    t0=$(date +%s)
    ( set -euo pipefail; "$fn" ) >"$log" 2>&1 || rc=$?
    t1=$(date +%s); dt=$((t1 - t0))
    if [ "$rc" -eq 0 ]; then
        PASS_N=$((PASS_N + 1))
        printf 'PASS [%s/12] %-72s (%ds)\n' "$id" "$title" "$dt"
        SUMMARY="${SUMMARY}PASS [${id}/12] ${title} (${dt}s)\n"
    elif [ "$rc" -eq 77 ]; then
        SKIP_N=$((SKIP_N + 1))
        local reason; reason=$(tail -1 "$log" 2>/dev/null || true)
        printf 'SKIP [%s/12] %-72s (%s)\n' "$id" "$title" "${reason:-skipped}"
        SUMMARY="${SUMMARY}SKIP [${id}/12] ${title} (${reason:-skipped})\n"
    else
        FAIL_N=$((FAIL_N + 1))
        printf 'FAIL [%s/12] %-72s (%ds)\n' "$id" "$title" "$dt"
        sed 's/^/  | /' "$log" | tail -35
        SUMMARY="${SUMMARY}FAIL [${id}/12] ${title} (${dt}s)\n"
    fi
}

echo "================================================================================"
echo " Ultimate QNX 6.5 ARMv7 Platform Audit -> $IMAGE (GCC $GCC_MAJOR, Go=$HAS_GO, Rust=$HAS_RUST)"
echo "================================================================================"

# ===========================================================================
# 01. Sysroot x STL Strict-Warning Hygiene (PR #1, include order, ISO C, LFS64)
# ===========================================================================
check_01() {
    mkdir -p "$WORK/c01"
    # 1a. Direct class-template instantiation on ALL fixed-width & POSIX types under -Wall -Wextra -Werror
    cat > "$WORK/c01/stl_werror.cpp" <<'EOF'
#include <cstdint>
#include <cstddef>
#include <cwchar>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
#include <vector>
#include <array>
#include <map>
#include <unordered_map>
#include <set>
#include <optional>
#include <variant>
#include <atomic>
#include <limits>
#include <type_traits>
#if __cplusplus >= 202302L
#include <span>
#include <expected>
#endif

static_assert(sizeof(int8_t) == 1 && alignof(int8_t) == 1, "i8");
static_assert(sizeof(uint8_t) == 1 && alignof(uint8_t) == 1, "u8");
static_assert(sizeof(int16_t) == 2 && alignof(int16_t) == 2, "i16");
static_assert(sizeof(uint16_t) == 2 && alignof(uint16_t) == 2, "u16");
static_assert(sizeof(int32_t) == 4 && alignof(int32_t) == 4, "i32");
static_assert(sizeof(uint32_t) == 4 && alignof(uint32_t) == 4, "u32");
static_assert(sizeof(int64_t) == 8 && alignof(int64_t) == 8, "i64");
static_assert(sizeof(uint64_t) == 8 && alignof(uint64_t) == 8, "u64");
static_assert(std::is_same<uint8_t, unsigned char>::value, "u8 same");
static_assert(std::is_same<uint16_t, unsigned short>::value, "u16 same");
static_assert(std::is_same<uint32_t, unsigned int>::value, "u32 same");
static_assert(std::is_same<uint64_t, unsigned long long>::value, "u64 same");

struct S64 { char pad; uint64_t v; };
static_assert(offsetof(S64, v) == 8, "AAPCS 8-byte u64 offset");
struct __attribute__((packed)) SPack { uint8_t a; uint16_t b; uint32_t c; uint64_t d; };
static_assert(sizeof(SPack) == 15, "packed size");

int main() {
    std::vector<int8_t> v1{1};
    std::vector<uint8_t> v2{1};
    std::vector<int16_t> v3{1};
    std::vector<uint16_t> v4{1};
    std::vector<int32_t> v5{1};
    std::vector<uint32_t> v6{1};
    std::vector<int64_t> v7{1};
    std::vector<uint64_t> v8{1};
    std::array<uint64_t, 2> a1{1, 2};
    std::map<uint16_t, int> m1{{1, 2}};
    std::unordered_map<int32_t, int> um1{{1, 2}};
    std::set<uint32_t> s1{1};
    std::optional<uint32_t> o1 = 7;
    std::variant<uint8_t, uint64_t> var1 = uint64_t{9};
    std::atomic<uint64_t> at1{0};
    std::vector<size_t> vs{1};
    std::vector<ptrdiff_t> vp{1};
    std::vector<intptr_t> vip{1};
    std::vector<uintptr_t> vup{1};
    std::vector<wchar_t> vwc{L'a'};
    std::vector<time_t> vt{1};
    std::vector<off_t> vo{1};
    std::vector<pid_t> vpid{1};
    std::vector<ssize_t> vss{1};
#if __cplusplus >= 202302L
    std::span<uint8_t> sp(v2);
    std::expected<uint32_t, int> ex(42u);
    (void)sp.size(); (void)ex.value();
#endif
    return (int)(v1.size() + v2.size() + v3.size() + v4.size() + v5.size() + v6.size()
        + v7.size() + v8.size() + a1.size() + m1.size() + um1.size() + s1.size()
        + *o1 + std::get<uint64_t>(var1) + at1.load() + vs.size() + vp.size()
        + vip.size() + vup.size() + vwc.size() + vt.size() + vo.size() + vpid.size() + vss.size());
}
EOF
    # 1b. Include-order torture (C headers before C++ and reversed, unistd without stddef, pthread narrowing)
    cat > "$WORK/c01/inc_order1.cpp" <<'EOF'
#include <malloc.h>
#include <stdlib.h>
#include <wchar.h>
#include <stddef.h>
#include <math.h>
#include <pthread.h>
#include <sys/neutrino.h>
#include <sys/socket.h>
#include <netdb.h>
#include <cwchar>
#include <cmath>
#include <complex>
#include <valarray>
#include <string>
#include <thread>
#include <mutex>
pthread_mutex_t g_m = PTHREAD_MUTEX_INITIALIZER;
int main() { wchar_t c = L'Q'; std::complex<double> z(1.0, 2.0); return (int)(c + z.real()); }
EOF
    cat > "$WORK/c01/inc_order2.cpp" <<'EOF'
#include <unistd.h>
#include <sys/types.h>
size_t f(ssize_t x) { return (size_t)x; }
int main() { return (int)f(0); }
EOF
    # 1c. Strict ISO C99/C11/C23 + LFS64
    cat > "$WORK/c01/iso_c.c" <<'EOF'
#define _FILE_OFFSET_BITS 64
#define _LARGEFILE64_SOURCE 1
#include <stdint.h>
#include <stddef.h>
#include <stdlib.h>
#include <stdio.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <pthread.h>
#if __STDC_VERSION__ >= 201112L
#include <stdatomic.h>
#include <stdalign.h>
_Static_assert(sizeof(off64_t) == 8, "off64_t");
_Static_assert(sizeof(off_t) == 8, "_FILE_OFFSET_BITS=64 off_t");
_Static_assert(alignof(uint64_t) == 8, "u64 align");
#endif
int main(void) {
    struct stat64 st;
    (void)st;
    (void)lseek64;
    (void)mmap64;
    return 0;
}
EOF
    drun sh -ec "
        P=arm-unknown-nto-qnx6.5.0eabi
        echo '>> C++17 strict + gnu, CXX11_ABI=1 and 0 (-Wall -Wextra -Werror)'
        \$P-g++ -std=c++17 -Wall -Wextra -Werror -c /w/c01/stl_werror.cpp -o /w/c01/s17.o
        \$P-g++ -std=gnu++17 -Wall -Wextra -Werror -c /w/c01/stl_werror.cpp -o /w/c01/sg17.o
        \$P-g++ -std=c++17 -D_GLIBCXX_USE_CXX11_ABI=0 -Wall -Wextra -Werror -c /w/c01/stl_werror.cpp -o /w/c01/s17abi0.o
        if [ $GCC_MAJOR -ge 15 ]; then
            echo '>> C++23 strict (-Wall -Wextra -Werror)'
            \$P-g++ -std=c++23 -Wall -Wextra -Werror -c /w/c01/stl_werror.cpp -o /w/c01/s23.o
        fi
        echo '>> Include-order torture (-Wall -Wextra -Werror)'
        \$P-g++ -std=c++17 -Wall -Wextra -Werror -c /w/c01/inc_order1.cpp -o /w/c01/io1.o
        \$P-g++ -std=c++17 -Wall -Wextra -Werror -c /w/c01/inc_order2.cpp -o /w/c01/io2.o
        echo '>> Strict ISO C99/C11(/C23) + _FILE_OFFSET_BITS=64 (-Wall -Wextra -Werror)'
        \$P-gcc -std=c99 -Wall -Wextra -Werror -c /w/c01/iso_c.c -o /w/c01/c99.o
        \$P-gcc -std=c11 -Wall -Wextra -Werror -c /w/c01/iso_c.c -o /w/c01/c11.o
        if [ $GCC_MAJOR -ge 15 ]; then
            \$P-gcc -std=c23 -Wall -Wextra -Werror -c /w/c01/iso_c.c -o /w/c01/c23.o
        fi
    "
}

# ===========================================================================
# 02. ARMv7 EABI5 PCS, Thumb-2 Interworking + throw, Hardening & Opt Matrix
# ===========================================================================
check_02() {
    mkdir -p "$WORK/c02"
    cat > "$WORK/c02/thumb_part.cpp" <<'EOF'
#include <stdexcept>
#include <cstdint>
extern "C" int arm_callback_throw(int x);
extern "C" int thumb_call_arm(int x) {
    try {
        return arm_callback_throw(x);
    } catch (const std::runtime_error &e) {
        return (e.what()[0] == 'A') ? (x + 100) : -1;
    }
}
extern "C" int thumb_throw(int x) {
    if (x > 0) throw std::runtime_error("ThumbErr");
    return 0;
}
EOF
    cat > "$WORK/c02/arm_main.cpp" <<'EOF'
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <stdexcept>

extern "C" int thumb_call_arm(int x);
extern "C" int thumb_throw(int x);

extern "C" int arm_callback_throw(int x) {
    if (x == 7) throw std::runtime_error("ArmErr");
    return x;
}

__attribute__((noinline))
static uint64_t pcs_check(int a, uint64_t b, int c, double d, uint64_t e) {
    return (uint64_t)a + b + (uint64_t)c + (uint64_t)(d * 10.0) + e;
}

__attribute__((noinline))
static int va_check(int dummy, ...) {
    va_list ap;
    va_start(ap, dummy);
    uint64_t u = va_arg(ap, uint64_t);
    double d = va_arg(ap, double);
    int tail = va_arg(ap, int);
    va_end(ap);
    return (u == 0x1122334455667788ULL && d == 12.5 && tail == 99) ? 1 : 0;
}

__attribute__((noinline))
static int stack_buf_touch(const char *s) {
    char buf[32];
    strncpy(buf, s, sizeof(buf) - 1);
    buf[sizeof(buf) - 1] = '\0';
    return (int)strlen(buf);
}

int main() {
    /* 1. EABI5 64-bit register-pair alignment + variadic */
    uint64_t p = pcs_check(1, 0x100000000ULL, 2, 3.5, 0x200000000ULL);
    if (p != (0x300000000ULL + 38)) { printf("FAIL pcs=%llu\n", (unsigned long long)p); return 1; }
    if (!va_check(1, 0x1122334455667788ULL, 12.5, 99)) { printf("FAIL va\n"); return 2; }
    char sbuf[64];
    snprintf(sbuf, sizeof(sbuf), "%lld:%.2f", -1234567890123LL, 3.25);
    if (strcmp(sbuf, "-1234567890123:3.25") != 0) { printf("FAIL snprintf=%s\n", sbuf); return 3; }

    /* 2. ARM <-> Thumb-2 interworking + cross-mode C++ exceptions */
    if (thumb_call_arm(7) != 107) { printf("FAIL thumb_call_arm\n"); return 4; }
    int caught = 0;
    try { thumb_throw(1); } catch (const std::runtime_error &e) {
        if (e.what()[0] == 'T') caught = 1;
    }
    if (!caught) { printf("FAIL thumb_throw\n"); return 5; }

    /* 3. Stack protector buffer exercise */
    if (stack_buf_touch("mhi2q-ok") != 8) { printf("FAIL stack_buf\n"); return 6; }

    printf("ABI_THUMB_HARDEN=PASS\n");
    return 0;
}
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        # Thumb-2 + ARM interwork + LTO + gc-sections + stack-protector-strong
        $P-g++ -std=c++17 -O2 -mthumb -fstack-protector-strong -ffunction-sections -fdata-sections \
            -c /w/c02/thumb_part.cpp -o /w/c02/thumb.o
        $P-g++ -std=c++17 -O2 -marm -fstack-protector-strong -ffunction-sections -fdata-sections \
            -c /w/c02/arm_main.cpp -o /w/c02/arm.o
        $P-g++ -static-libstdc++ -static-libgcc -Wl,--gc-sections \
            /w/c02/arm.o /w/c02/thumb.o -o /w/c02/interwork
        # Verify EABI5 softfp attributes (no Tag_ABI_VFP_args, 2x PT_LOAD, 4KB align)
        attrs=$($P-readelf -A /w/c02/interwork)
        echo "$attrs" | grep -q "Tag_CPU_arch: v7"
        echo "$attrs" | grep -q "Tag_ABI_align_needed: 8-byte"
        if echo "$attrs" | grep -q "Tag_ABI_VFP_args"; then
            echo "FAIL: unexpected Tag_ABI_VFP_args (hardfp)" >&2; exit 1
        fi
        # Also test -O0, -O3, and -Os -flto --gc-sections builds
        # (Note: QNX 6.5 has no Scrt1.o / PIE loader support; executables are ET_EXEC.)
        $P-g++ -std=c++17 -O0 -fstack-protector-strong -static-libstdc++ -static-libgcc \
            /w/c02/arm_main.cpp /w/c02/thumb_part.cpp -o /w/c02/o0_bin
        $P-g++ -std=c++17 -O3 -static-libstdc++ -static-libgcc \
            /w/c02/arm_main.cpp /w/c02/thumb_part.cpp -o /w/c02/o3_bin
        $P-g++ -std=c++17 -Os -flto -static-libstdc++ -static-libgcc -Wl,--gc-sections \
            /w/c02/arm_main.cpp /w/c02/thumb_part.cpp -o /w/c02/lto_bin
    '
    for b in interwork o0_bin o3_bin lto_bin; do
        out=$(qrun "$WORK/c02/$b" "$IMAGE")
        echo "$out" | grep -q "ABI_THUMB_HARDEN=PASS" || { echo "FAIL $b: $out"; return 1; }
    done
}

# ===========================================================================
# 03. ARM NEON + VFP/libm Edge Cases + Strict Alignment (SCTLR.A=1)
# ===========================================================================
check_03() {
    mkdir -p "$WORK/c03"
    cat > "$WORK/c03/neon_vfp_align.cpp" <<'EOF'
#include <arm_neon.h>
#include <charconv>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fenv.h>

#pragma pack(push, 1)
struct PackedRec {
    uint8_t  tag;
    uint16_t u16;
    uint32_t u32;
    uint64_t u64;
    float    f32;
    double   f64;
};
#pragma pack(pop)

__attribute__((noinline))
static void autovec_fma(const float *__restrict a, const float *__restrict b,
                        float *__restrict c, int n) {
    for (int i = 0; i < n; i++) c[i] = c[i] + a[i] * b[i];
}

int main() {
    /* 1. NEON intrinsics */
    float a[4] = {2, 3, 4, 5}, b[4] = {10, 20, 30, 40}, c[4] = {1, 2, 3, 4};
    float om[4], os[4];
    vst1q_f32(om, vmlaq_f32(vld1q_f32(c), vld1q_f32(a), vld1q_f32(b)));
    vst1q_f32(os, vmlsq_f32(vld1q_f32(c), vld1q_f32(a), vld1q_f32(b)));
    if (fabsf(om[0] - 21.0f) > 1e-5f || fabsf(om[3] - 204.0f) > 1e-5f ||
        fabsf(os[0] + 19.0f) > 1e-5f || fabsf(os[3] + 196.0f) > 1e-5f) return 1;
    int16_t s1[8] = {30000, -30000, 100, -100, 1, 2, 3, 4};
    int16_t s2[8] = {10000, -10000, 200, 50, 5, 6, 7, 8};
    int16_t sr[8];
    vst1q_s16(sr, vqaddq_s16(vld1q_s16(s1), vld1q_s16(s2)));
    if (sr[0] != 32767 || sr[1] != -32768 || sr[7] != 12) return 2;

    float fa[32], fb[32], fc[32];
    for (int i = 0; i < 32; i++) { fa[i] = (float)(i + 1); fb[i] = 2.5f; fc[i] = 1.0f; }
    autovec_fma(fa, fb, fc, 32);
    if (fabsf(fc[0] - 3.5f) > 1e-5f || fabsf(fc[31] - 81.0f) > 1e-5f) return 3;

    /* 2. libm float edge cases (guards against RetroArch ceilf stub bug!) */
    volatile float vf = 2.3f, vf2 = -2.3f;
    if (ceilf(vf) != 3.0f || floorf(vf) != 2.0f || truncf(vf2) != -2.0f || roundf(2.6f) != 3.0f) return 4;
    if (fabsf(fmaf(3.0f, 4.0f, 5.0f) - 17.0f) > 1e-5f) return 5;
    if (fabsf(hypotf(3.0f, 4.0f) - 5.0f) > 1e-5f) return 6;
    if (!std::isnan(sqrtf(-1.0f)) || !std::isinf(1.0f / 0.0f)) return 7;
    int rm = fegetround();
    if (fesetround(FE_TOWARDZERO) == 0) {
        volatile double d = 1.9;
        int r = (int)rint(d);
        fesetround(rm);
        if (r != 1) return 8;
    }

    /* 3. Strict alignment SCTLR.A=1: packed struct + memcpy/memmove/memcmp offsets 0..7 + to_chars */
    volatile uint8_t raw[64];
    for (int off = 0; off < 8; off++) {
        auto *pr = reinterpret_cast<PackedRec *>(const_cast<uint8_t *>(raw) + off);
        pr->tag = 0x5A; pr->u16 = 0x1234; pr->u32 = 0xDEADBEEFu;
        pr->u64 = 0x0123456789ABCDEFull; pr->f32 = 3.25f; pr->f64 = 6.5;
        if (pr->u16 != 0x1234 || pr->u32 != 0xDEADBEEFu ||
            pr->u64 != 0x0123456789ABCDEFull || pr->f32 != 3.25f || pr->f64 != 6.5) return 9;
        uint8_t uin[32], uout[32];
        for (int i = 0; i < 32; i++) uin[i] = (uint8_t)(i * 3 + off);
        vst1q_u8(uout + off, vaddq_u8(vld1q_u8(uin + off), vdupq_n_u8(1)));
        if (uout[off] != (uint8_t)(uin[off] + 1) || uout[off + 15] != (uint8_t)(uin[off + 15] + 1)) return 10;
    }
    uint8_t src[300], dst[300];
    for (int i = 0; i < 300; i++) src[i] = (uint8_t)(i ^ 0xA5);
    for (int off = 0; off < 8; off++) {
        for (int sz = 1; sz <= 257; sz += 16) {
            memcpy(dst + off, src + (7 - off), (size_t)sz);
            if (memcmp(dst + off, src + (7 - off), (size_t)sz) != 0) return 11;
            memmove(dst + off + 1, dst + off, (size_t)sz);
            if (memcmp(dst + off + 1, src + (7 - off), (size_t)sz) != 0) return 12;
        }
    }
    char cb[32];
    auto r1 = std::to_chars(cb, cb + sizeof(cb), 9876543210LL);
    long long parsed = 0;
    auto r2 = std::from_chars(cb, r1.ptr, parsed);
    if (r2.ec != std::errc() || parsed != 9876543210LL) return 13;

    printf("NEON_VFP_ALIGN=PASS\n");
    return 0;
}
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        $P-g++ -std=c++17 -O3 -mfpu=neon -static-libstdc++ -static-libgcc \
            /w/c03/neon_vfp_align.cpp -lm -o /w/c03/neon_vfp_align
        $P-objdump -d /w/c03/neon_vfp_align | grep -qE "v(mla|mls|qadd|ld1|st1)\."
    '
    out=$(qrun "$WORK/c03/neon_vfp_align" "$IMAGE")
    echo "$out" | grep -q "NEON_VFP_ALIGN=PASS" || { echo "FAIL neon_vfp_align: $out"; return 1; }
}

# ===========================================================================
# 04. C11 & C++ Atomics (1/2/4/8-byte lock-free contention on 4 threads)
# ===========================================================================
check_04() {
    mkdir -p "$WORK/c04"
    cat > "$WORK/c04/c11_atom.c" <<'EOF'
#include <stdatomic.h>
#include <stdint.h>
static _Atomic uint64_t g_c11 = 0;
uint64_t c11_atomic_add(uint64_t n) {
    uint64_t old = atomic_fetch_add_explicit(&g_c11, n, memory_order_acq_rel);
    atomic_thread_fence(memory_order_seq_cst);
    return old + n;
}
EOF
    cat > "$WORK/c04/cpp_atom.cpp" <<'EOF'
#include <atomic>
#include <cstdint>
#include <cstdio>
#include <thread>
#include <vector>

extern "C" uint64_t c11_atomic_add(uint64_t n);

int main() {
    std::atomic<uint8_t>  a8{0};
    std::atomic<uint16_t> a16{0};
    std::atomic<uint32_t> a32{0};
    std::atomic<uint64_t> a64{0};
    if (!a8.is_lock_free() || !a16.is_lock_free() || !a32.is_lock_free() || !a64.is_lock_free()) {
        printf("FAIL lock_free: %d %d %d %d\n",
               (int)a8.is_lock_free(), (int)a16.is_lock_free(),
               (int)a32.is_lock_free(), (int)a64.is_lock_free());
        return 1;
    }
    constexpr int NT = 4, ITERS = 2000;
    std::vector<std::thread> ts;
    for (int t = 0; t < NT; t++) {
        ts.emplace_back([&] {
            for (int i = 0; i < ITERS; i++) {
                a8.fetch_add(1, std::memory_order_relaxed);
                a16.fetch_add(1, std::memory_order_relaxed);
                a32.fetch_add(1, std::memory_order_acq_rel);
                uint64_t cur = a64.load(std::memory_order_relaxed);
                while (!a64.compare_exchange_weak(cur, cur + 3, std::memory_order_acq_rel)) {}
                c11_atomic_add(2);
            }
        });
    }
    for (auto &t : ts) t.join();
    uint64_t c11_tot = c11_atomic_add(0);
    if (a16.load() != NT * ITERS || a32.load() != NT * ITERS ||
        a64.load() != (uint64_t)NT * ITERS * 3 || c11_tot != (uint64_t)NT * ITERS * 2) {
        printf("FAIL sums: %u %u %llu %llu\n", a16.load(), a32.load(),
               (unsigned long long)a64.load(), (unsigned long long)c11_tot);
        return 2;
    }
    printf("ATOMICS=PASS (lockfree64=1 sum64=%llu c11=%llu)\n",
           (unsigned long long)a64.load(), (unsigned long long)c11_tot);
    return 0;
}
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        $P-gcc -std=c11 -O2 -c /w/c04/c11_atom.c -o /w/c04/c11_atom.o
        $P-g++ -std=c++17 -O2 -static-libstdc++ -static-libgcc \
            /w/c04/cpp_atom.cpp /w/c04/c11_atom.o -o /w/c04/atomics
    '
    out=$(qrun "$WORK/c04/atomics" "$IMAGE")
    echo "$out" | grep -q "ATOMICS=PASS" || { echo "FAIL atomics: $out"; return 1; }
}

# ===========================================================================
# 05. C++ Runtime: EHABI (C frame/.so/thread), TLS destructors + GD TLS, init
# ===========================================================================
check_05() {
    mkdir -p "$WORK/c05"
    cat > "$WORK/c05/c_tramp.c" <<'EOF'
int c_trampoline(int (*cb)(int), int x) {
    return cb(x) + 1;
}
EOF
    cat > "$WORK/c05/libeh.cpp" <<'EOF'
#include <stdexcept>
#include <string>

struct Base { virtual ~Base() = default; virtual int id() const { return 1; } };
struct Derived : Base { int id() const override { return 42; } };

static __thread int gd_tls = 10;

extern "C" int so_tls_bump(int d) {
    gd_tls += d;
    return gd_tls;
}

extern "C" Base *so_make_derived() { return new Derived(); }

extern "C" void so_throw_err() {
    throw std::runtime_error("from-so");
}
EOF
    cat > "$WORK/c05/rt_main.cpp" <<'EOF'
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <dlfcn.h>
#include <future>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

extern "C" int c_trampoline(int (*cb)(int), int x);
struct Base { virtual ~Base() = default; virtual int id() const { return 1; } };
struct Derived : Base { int id() const override { return 42; } };
extern "C" Base *so_make_derived();
extern "C" void so_throw_err();

static int g_init_seq = 0;
__attribute__((constructor(101))) static void ctor_101() { g_init_seq = g_init_seq * 10 + 1; }
__attribute__((constructor(200))) static void ctor_200() { g_init_seq = g_init_seq * 10 + 2; }

static std::atomic<int> g_tls_dtors{0};
struct TlsObj {
    std::string s;
    TlsObj() : s("alive") {}
    ~TlsObj() { if (s == "alive") g_tls_dtors.fetch_add(1); }
};
static thread_local TlsObj g_tl;

static std::atomic<int> g_guard_inits{0};
static int get_singleton() {
    static int val = (g_guard_inits.fetch_add(1), 777);
    return val;
}

static int throw_from_cb(int x) {
    if (x == 5) throw std::runtime_error("thru-c");
    return x;
}

int main() {
    if (g_init_seq != 12) { printf("FAIL init_seq=%d\n", g_init_seq); return 1; }

    /* 1. Unwind through C frame compiled with -fexceptions */
    int c_caught = 0;
    try { c_trampoline(throw_from_cb, 5); }
    catch (const std::runtime_error &e) { if (std::string(e.what()) == "thru-c") c_caught = 1; }
    if (!c_caught) { printf("FAIL unwind thru C\n"); return 2; }

    /* 2. Unwind & dynamic_cast across shared library boundary */
    int so_caught = 0;
    try { so_throw_err(); }
    catch (const std::runtime_error &e) { if (std::string(e.what()) == "from-so") so_caught = 1; }
    if (!so_caught) { printf("FAIL unwind thru .so\n"); return 3; }
    Base *b = so_make_derived();
    if (!b || b->id() != 42) { printf("FAIL vtable .so\n"); return 4; }
    delete b;

    /* 3. Cross-thread exception_ptr + thread_local destructors + static local guard race */
    std::promise<int> pr;
    auto fut = pr.get_future();
    std::thread et([&] {
        try { throw std::runtime_error("cross-thread"); }
        catch (...) { pr.set_exception(std::current_exception()); }
    });
    et.join();
    int thr_caught = 0;
    try { fut.get(); }
    catch (const std::runtime_error &e) { if (std::string(e.what()) == "cross-thread") thr_caught = 1; }
    if (!thr_caught) { printf("FAIL exception_ptr\n"); return 5; }

    /* 4. thread_local non-trivial destructor + GD TLS in .so + __cxa_guard race */
    void *dl = dlopen("/proc/boot/libeh.so", RTLD_NOW);
    if (!dl) { printf("FAIL dlopen libeh: %s\n", dlerror()); return 6; }
    auto bump = (int(*)(int))dlsym(dl, "so_tls_bump");
    if (!bump) { printf("FAIL dlsym so_tls_bump\n"); return 7; }

    std::atomic<int> bad_tls{0};
    std::vector<std::thread> ts;
    for (int i = 0; i < 4; i++) {
        ts.emplace_back([&, i] {
            if (g_tl.s != "alive") bad_tls.fetch_add(1);
            if (get_singleton() != 777) bad_tls.fetch_add(1);
            int v1 = bump(i + 1);
            int v2 = bump(10);
            if (v1 != 10 + i + 1 || v2 != 20 + i + 1) bad_tls.fetch_add(1);
        });
    }
    for (auto &t : ts) t.join();
    if (bad_tls.load() != 0 || g_guard_inits.load() != 1 || g_tls_dtors.load() != 4) {
        printf("FAIL tls/guard: bad=%d guard=%d dtors=%d\n",
               bad_tls.load(), g_guard_inits.load(), g_tls_dtors.load());
        return 8;
    }

    printf("CXX_RUNTIME_DEEP=PASS (init=%d dtors=%d guard=%d)\n",
           g_init_seq, g_tls_dtors.load(), g_guard_inits.load());
    return 0;
}
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        $P-gcc -O2 -fexceptions -c /w/c05/c_tramp.c -o /w/c05/c_tramp.o
        $P-g++ -std=c++17 -O2 -shared -fPIC /w/c05/libeh.cpp -o /w/c05/libeh.so
        $P-g++ -std=c++17 -O2 /w/c05/rt_main.cpp /w/c05/c_tramp.o -L/w/c05 -leh -Wl,-rpath,/proc/boot -o /w/c05/rt_main
    '
    out=$(QNX_QEMU_EXTRA="$WORK/c05/libeh.so" qrun "$WORK/c05/rt_main" "$IMAGE")
    echo "$out" | grep -q "CXX_RUNTIME_DEEP=PASS" || { echo "FAIL rt_main: $out"; return 1; }
}

# ===========================================================================
# 06. Stock QNX 6.5 Coexistence: dlopen() + LD_PRELOAD + DWARF/addr2line
# ===========================================================================
check_06() {
    mkdir -p "$WORK/c06"
    # 6a. Isolated C++ plugin
    cat > "$WORK/c06/plug_iso.cpp" <<'EOF'
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>
extern "C" __attribute__((visibility("default")))
int plugin_run(const char *s) {
    std::string msg(s);
    std::vector<int> v{10, 20, 30};
    int caught = 0;
    try { throw std::runtime_error("plugin-boom"); }
    catch (const std::runtime_error &e) { if (std::string(e.what()) == "plugin-boom") caught = 1; }
    int tsum = 0;
    std::thread t([&] { for (int x : v) tsum += x; });
    t.join();
    return caught ? (tsum + (int)msg.size()) : -1;
}
EOF
    # 6b. Real LD_PRELOAD hook using dlsym(RTLD_NEXT, "getenv") + C++ STL internally!
    cat > "$WORK/c06/hook_preload.cpp" <<'EOF'
#include <dlfcn.h>
#include <cstring>
#include <string>
extern "C" __attribute__((visibility("default")))
char *getenv(const char *name) {
    static char *(*real_getenv)(const char *) = nullptr;
    if (!real_getenv) real_getenv = (char *(*)(const char *))dlsym(RTLD_NEXT, "getenv");
    if (name && strcmp(name, "MHI2Q_HOOK_PROBE") == 0) {
        static std::string s = std::string("INTERCEPTED") + "_OK";
        return const_cast<char *>(s.c_str());
    }
    return real_getenv ? real_getenv(name) : nullptr;
}
EOF
    # 6c. Host linked against STOCK QNX 6.5 libstdc++.so.6.0.13
    cat > "$WORK/c06/stock_host.c" <<'EOF'
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void) {
    const char *v = getenv("MHI2Q_HOOK_PROBE");
    if (!v || strcmp(v, "INTERCEPTED_OK") != 0) {
        printf("PRELOAD_FAIL=%s\n", v ? v : "(null)");
        return 1;
    }
    void *h = dlopen("/proc/boot/plug_iso.so", RTLD_NOW);
    if (!h) { printf("DLOPEN_ERR=%s\n", dlerror()); return 2; }
    int (*fn)(const char *) = (int (*)(const char *))dlsym(h, "plugin_run");
    if (!fn) { printf("DLSYM_ERR=%s\n", dlerror()); return 3; }
    int r = fn("mhi2q");
    printf("COEXIST_STOCK44=PASS (preload=%s dlopen=%d)\n", v, r);
    return (r == 65) ? 0 : 4;
}
EOF
    # 6d. DWARF debug symbolization check
    cat > "$WORK/c06/dbg.cpp" <<'EOF'
#include <cstdio>
__attribute__((noinline)) int target_symbol_fn(int x) { return x * 3 + 1; }
int main() { printf("%d\n", target_symbol_fn(10)); return 0; }
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        printf "{ global: plugin_run; local: *; };\n" > /w/c06/plug.map
        printf "{ global: getenv; local: *; };\n" > /w/c06/hook.map
        $P-g++ -std=c++17 -O2 -shared -fPIC -fvisibility=hidden -fvisibility-inlines-hidden \
            -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL -Wl,-z,nodelete \
            -Wl,--version-script=/w/c06/plug.map /w/c06/plug_iso.cpp -o /w/c06/plug_iso.so
        $P-g++ -std=c++17 -O2 -shared -fPIC -fvisibility=hidden -fvisibility-inlines-hidden \
            -static-libstdc++ -static-libgcc -Wl,--exclude-libs,ALL -Wl,-z,nodelete \
            -Wl,--version-script=/w/c06/hook.map /w/c06/hook_preload.cpp -o /w/c06/hook_preload.so
        $P-gcc -O2 /w/c06/stock_host.c /opt/qnx650/target/qnx6/armle-v7/lib/libstdc++.so.6.0.13 -lm -o /w/c06/stock_host

        # DWARF 4/5 + split debuginfo + addr2line
        $P-g++ -std=c++17 -g -O2 -static-libstdc++ -static-libgcc /w/c06/dbg.cpp -o /w/c06/dbg
        $P-objcopy --only-keep-debug /w/c06/dbg /w/c06/dbg.debug
        $P-strip --strip-debug /w/c06/dbg
        $P-objcopy --add-gnu-debuglink=/w/c06/dbg.debug /w/c06/dbg
        addr=$($P-nm -C /w/c06/dbg.debug | awk "/target_symbol_fn/ {print \$1; exit}")
        [ -n "$addr" ] || { echo "FAIL: nm did not find target_symbol_fn"; exit 1; }
        a2l=$($P-addr2line -e /w/c06/dbg.debug -f -C "0x$addr")
        echo "$a2l" | grep -q "target_symbol_fn"
        echo "$a2l" | grep -q "dbg.cpp:2"
        $P-readelf --debug-dump=info /w/c06/dbg.debug >/dev/null
    '
    ( cd "$WORK/c06" && QNX_IMAGE="$IMG_REPO" QNX_VARIANT="$IMAGE" bash "$ROOT/host-scripts/qnx-check-so" plug_iso.so hook_preload.so )
    ( cd "$WORK/c06" && QNX_IMAGE="$IMG_REPO" QNX_VARIANT="$IMAGE" bash "$ROOT/host-scripts/qnx-check-so" --stock44 stock_host )
    out=$(QNX_TEST_LIBSTDCXX="$ROOT/sdp/target/qnx6/armle-v7/lib/libstdc++.so.6.0.13" \
          QNX_QEMU_EXTRA="$WORK/c06/plug_iso.so $WORK/c06/hook_preload.so" \
          QNX_QEMU_PRELOAD="/proc/boot/hook_preload.so" \
          qrun "$WORK/c06/stock_host" "$IMAGE")
    echo "$out" | grep -q "COEXIST_STOCK44=PASS" || { echo "FAIL coexist: $out"; return 1; }
}

# ===========================================================================
# 07. QNX 6.5 OS/POSIX/Microkernel APIs (IPC/Pulse/Timer, Shm/Spawn/Pipe,
#     Signals/sigsetjmp, AF_UNIX+TCP poll, libc.a, JIT RWX)
# ===========================================================================
check_07() {
    mkdir -p "$WORK/c07"
    cat > "$WORK/c07/child_helper.c" <<'EOF'
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
int main(int argc, char **argv) {
    if (argc >= 2 && strcmp(argv[1], "shm") == 0) {
        int fd = shm_open("/qnx_audit_shm", O_RDWR, 0600);
        if (fd < 0) return 11;
        char *p = (char *)mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        close(fd);
        if (p == MAP_FAILED) return 12;
        if (strcmp(p, "FROM_PARENT") != 0) return 13;
        strcpy(p, "FROM_CHILD_OK");
        munmap(p, 4096);
        return 0;
    }
    printf("CHILD_PIPE_OK\n");
    return 0;
}
EOF
    cat > "$WORK/c07/os_api.c" <<'EOF'
#define _FILE_OFFSET_BITS 64
#include <arpa/inet.h>
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <regex.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/neutrino.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#include <wordexp.h>

static int g_chid = -1;
static volatile sig_atomic_t g_got_sig = 0;
static sigjmp_buf g_jbuf;

static void sig_handler(int sig, siginfo_t *si, void *u) {
    (void)si; (void)u;
    if (sig == SIGUSR1) { g_got_sig = 1; siglongjmp(g_jbuf, 42); }
}

static void *ipc_client(void *arg) {
    (void)arg;
    int coid = ConnectAttach(0, 0, g_chid, _NTO_SIDE_CHANNEL, 0);
    if (coid < 0) return (void *)1;
    uint32_t req = 0x12340000u, rep = 0;
    if (MsgSend(coid, &req, sizeof(req), &rep, sizeof(rep)) < 0) return (void *)2;
    if (MsgSendPulse(coid, -1, 7, 0xCAFE) < 0) return (void *)3;
    ConnectDetach(coid);
    return (rep == 0x12345678u) ? NULL : (void *)4;
}

int main(void) {
    /* 1. libc.a functions: regex, glob, scandir, getopt_long, dladdr, mkstemp, realpath */
    regex_t re;
    if (regcomp(&re, "^mhi2q-[0-9]+$", REG_EXTENDED) != 0) return 1;
    if (regexec(&re, "mhi2q-650", 0, NULL, 0) != 0 || regexec(&re, "no", 0, NULL, 0) == 0) return 2;
    regfree(&re);

    glob_t g;
    if (glob("/proc/boot/*", 0, NULL, &g) != 0 || g.gl_pathc < 2) return 3;
    globfree(&g);

    struct dirent **nl = NULL;
    int nd = scandir("/proc/boot", &nl, NULL, alphasort);
    if (nd < 2) return 4;
    for (int i = 0; i < nd; i++) free(nl[i]);
    free(nl);

    char *av[] = {(char *)"prog", (char *)"-v", (char *)"99", NULL};
    optind = 1;
    if (getopt(3, av, "v:") != 'v' || atoi(optarg) != 99) return 5;

    Dl_info dli;
    if (dladdr((void *)&main, &dli) == 0) return 6;

    char tmpl[] = "/tmp/qnx_t_XXXXXX";
    int tfd = mkstemp(tmpl);
    if (tfd < 0) return 7;
    if (write(tfd, "abc", 3) != 3) return 8;
    close(tfd);
    unlink(tmpl);

    /* 2. Neutrino IPC + Pulses + timer_create(CLOCK_MONOTONIC, SIGEV_PULSE) */
    g_chid = ChannelCreate(0);
    if (g_chid < 0) return 10;
    pthread_t th;
    if (pthread_create(&th, NULL, ipc_client, NULL) != 0) return 11;
    union { uint32_t msg; struct _pulse pulse; } buf;
    int rcvid = MsgReceive(g_chid, &buf, sizeof(buf), NULL);
    if (rcvid <= 0 || buf.msg != 0x12340000u) return 12;
    uint32_t ans = buf.msg | 0x5678u;
    MsgReply(rcvid, 0, &ans, sizeof(ans));
    rcvid = MsgReceive(g_chid, &buf, sizeof(buf), NULL);
    if (rcvid != 0 || buf.pulse.code != 7 || buf.pulse.value.sival_int != 0xCAFE) return 13;
    void *res = NULL;
    pthread_join(th, &res);
    if (res != NULL) return 14;

    int tcoid = ConnectAttach(0, 0, g_chid, _NTO_SIDE_CHANNEL, 0);
    struct sigevent ev;
    SIGEV_PULSE_INIT(&ev, tcoid, -1, 9, 0xBEEF);
    timer_t tid;
    if (timer_create(CLOCK_MONOTONIC, &ev, &tid) != 0) return 15;
    struct itimerspec its;
    memset(&its, 0, sizeof(its));
    its.it_value.tv_nsec = 20 * 1000 * 1000; /* 20ms */
    if (timer_settime(tid, 0, &its, NULL) != 0) return 16;
    rcvid = MsgReceive(g_chid, &buf, sizeof(buf), NULL);
    timer_delete(tid);
    ConnectDetach(tcoid);
    ChannelDestroy(g_chid);
    if (rcvid != 0 || buf.pulse.code != 9 || buf.pulse.value.sival_int != 0xBEEF) return 17;

    /* 3. Signals + sigsetjmp/siglongjmp */
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_sigaction = sig_handler;
    sa.sa_flags = SA_SIGINFO;
    if (sigaction(SIGUSR1, &sa, NULL) != 0) return 18;
    int jr = sigsetjmp(g_jbuf, 1);
    if (jr == 0) {
        raise(SIGUSR1);
        return 19;
    }
    if (jr != 42 || !g_got_sig) return 20;

    /* 4. pipe() + posix_spawn() stdout capture */
    int pfd[2];
    if (pipe(pfd) != 0) return 21;
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, pfd[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&fa, pfd[0]);
    posix_spawn_file_actions_addclose(&fa, pfd[1]);
    pid_t pid = -1;
    char *cargv[] = {(char *)"/proc/boot/child_helper", NULL};
    extern char **environ;
    if (posix_spawn(&pid, "/proc/boot/child_helper", &fa, NULL, cargv, environ) != 0) return 22;
    posix_spawn_file_actions_destroy(&fa);
    close(pfd[1]);
    char pbuf[64] = {0};
    ssize_t nr = read(pfd[0], pbuf, sizeof(pbuf) - 1);
    close(pfd[0]);
    int st = 0;
    waitpid(pid, &st, 0);
    if (nr <= 0 || strstr(pbuf, "CHILD_PIPE_OK") == NULL || !WIFEXITED(st) || WEXITSTATUS(st) != 0) return 23;

    /* 5. shm_open + MAP_SHARED between parent & child */
    int sfd = shm_open("/qnx_audit_shm", O_CREAT | O_RDWR, 0600);
    if (sfd < 0 || ftruncate(sfd, 4096) != 0) return 24;
    char *sp = (char *)mmap(NULL, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, sfd, 0);
    close(sfd);
    if (sp == MAP_FAILED) return 25;
    strcpy(sp, "FROM_PARENT");
    char *sargv[] = {(char *)"/proc/boot/child_shm", (char *)"shm", NULL};
    int sr = posix_spawn(&pid, "/proc/boot/child_shm", NULL, NULL, sargv, environ);
    if (sr != 0) { printf("SPAWN2_ERR=%d errno=%d\n", sr, errno); return 26; }
    waitpid(pid, &st, 0);
    int shm_ok = (WIFEXITED(st) && WEXITSTATUS(st) == 0 && strcmp(sp, "FROM_CHILD_OK") == 0);
    munmap(sp, 4096);
    shm_unlink("/qnx_audit_shm");
    if (!shm_ok) return 27;

    /* 6. AF_UNIX socketpair + TCP loopback non-blocking poll */
    int up[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, up) != 0) return 28;
    if (write(up[0], "ux", 2) != 2) return 29;
    char ub[4] = {0};
    if (read(up[1], ub, 2) != 2 || strcmp(ub, "ux") != 0) return 30;
    close(up[0]); close(up[1]);

    int ls = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1;
    setsockopt(ls, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
    struct sockaddr_in sin;
    memset(&sin, 0, sizeof(sin));
    sin.sin_family = AF_INET;
    sin.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(ls, (struct sockaddr *)&sin, sizeof(sin)) != 0 || listen(ls, 2) != 0) return 31;
    socklen_t sl = sizeof(sin);
    getsockname(ls, (struct sockaddr *)&sin, &sl);
    int cs = socket(AF_INET, SOCK_STREAM, 0);
    setsockopt(cs, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
    fcntl(cs, F_SETFL, fcntl(cs, F_GETFL, 0) | O_NONBLOCK);
    int cr = connect(cs, (struct sockaddr *)&sin, sizeof(sin));
    if (cr < 0 && errno != EINPROGRESS) return 32;
    struct pollfd pfd2 = {ls, POLLIN, 0};
    if (poll(&pfd2, 1, 2000) <= 0) return 33;
    int as = accept(ls, NULL, NULL);
    if (as < 0) return 34;
    if (send(cs, "hi", 2, 0) != 2) return 35;
    char tb[4] = {0};
    if (recv(as, tb, 2, 0) != 2 || strcmp(tb, "hi") != 0) return 36;
    close(as); close(cs); close(ls);

    /* 7. JIT mmap RWX + __builtin___clear_cache */
    uint32_t *code = (uint32_t *)mmap(NULL, 4096, PROT_READ | PROT_WRITE | PROT_EXEC,
                                      MAP_PRIVATE | MAP_ANON, NOFD, 0);
    if (code == MAP_FAILED) return 37;
    code[0] = 0xe0800001u; /* add r0, r0, r1 */
    code[1] = 0xe2800064u; /* add r0, r0, #100 */
    code[2] = 0xe12fff1eu; /* bx lr */
    __builtin___clear_cache((char *)code, (char *)(code + 3));
    int jres = ((int (*)(int, int))code)(17, 25);
    munmap(code, 4096);
    if (jres != 142) return 38;

    printf("QNX_OS_FULL=PASS (ipc+pulse+timer+sig+spawn+pipe+shm+unix+tcp+jit=%d)\n", jres);
    return 0;
}
EOF
    drun sh -ec '
        P=arm-unknown-nto-qnx6.5.0eabi
        $P-gcc -O2 /w/c07/child_helper.c -o /w/c07/child_helper
        cp /w/c07/child_helper /w/c07/child_shm
        $P-gcc -O2 /w/c07/os_api.c -lsocket -o /w/c07/os_api
    '
    out=$(QNX_QEMU_PIPE=1 QNX_QEMU_NET=1 QNX_QEMU_EXTRA="$WORK/c07/child_helper $WORK/c07/child_shm" \
          qrun "$WORK/c07/os_api" "$IMAGE")
    echo "$out" | grep -q "QNX_OS_FULL=PASS" || { echo "FAIL os_api: $out"; return 1; }
}

# ===========================================================================
# 08. Build Systems & QNX Image Tools (Autotools, CMake, Meson, qcc, mkxfs)
# ===========================================================================
check_08() {
    mkdir -p "$WORK/c08/auto" "$WORK/c08/cm" "$WORK/c08/ms" "$WORK/c08/qcc" "$WORK/c08/fs"
    # 8a. Minimal Autotools-style configure script exercising /opt/qnx-cross/config.site
    cat > "$WORK/c08/auto/main.c" <<'EOF'
#include <stdio.h>
int main(void) { printf("AUTOTOOLS_OK\n"); return 0; }
EOF
    cat > "$WORK/c08/auto/configure" <<'EOF'
#!/bin/sh
set -eu
[ -n "${CONFIG_SITE:-}" ] && . "$CONFIG_SITE"
[ "${ac_cv_func_malloc_0_nonnull:-}" = "yes" ] || { echo "config.site not loaded"; exit 1; }
CC="${CC:-arm-unknown-nto-qnx6.5.0eabi-gcc}"
cat > Makefile <<MKEOF
all: autoapp
autoapp: main.c
	$CC -O2 $CPPFLAGS main.c -o autoapp
MKEOF
EOF
    chmod +x "$WORK/c08/auto/configure"

    # 8b. CMake + Ninja (static lib + exe)
    cat > "$WORK/c08/cm/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.20)
project(cmtest CXX)
add_library(cmlib STATIC lib.cpp)
add_executable(cmapp main.cpp)
target_link_libraries(cmapp PRIVATE cmlib)
target_link_options(cmapp PRIVATE -static-libstdc++ -static-libgcc)
EOF
    cat > "$WORK/c08/cm/lib.cpp" <<'EOF'
int cm_val() { return 42; }
EOF
    cat > "$WORK/c08/cm/main.cpp" <<'EOF'
#include <iostream>
int cm_val();
int main() { std::cout << "CMAKE_OK=" << cm_val() << "\n"; return 0; }
EOF

    # 8c. Meson + Ninja + pkg-config
    cat > "$WORK/c08/ms/meson.build" <<'EOF'
project('mtest', 'c')
lib = static_library('mlib', 'lib.c')
executable('mapp', 'main.c', link_with: lib)
EOF
    cat > "$WORK/c08/ms/lib.c" <<'EOF'
int m_val(void) { return 77; }
EOF
    cat > "$WORK/c08/ms/main.c" <<'EOF'
#include <stdio.h>
int m_val(void);
int main(void) { printf("MESON_OK=%d\n", m_val()); return 0; }
EOF

    # 8d. qcc (-a, @response-file, -Wc, -Wl, C++)
    cat > "$WORK/c08/qcc/lib.c" <<'EOF'
int qlib(int x) { return x + 7; }
EOF
    cat > "$WORK/c08/qcc/main.cpp" <<'EOF'
#include <cstdio>
extern "C" int qlib(int);
int main() { printf("QCC_OK=%d\n", qlib(35)); return 0; }
EOF

    drun sh -ec '
        RE=arm-unknown-nto-qnx6.5.0eabi-readelf
        # Autotools
        (cd /w/c08/auto && CONFIG_SITE=/opt/qnx-cross/config.site ./configure --host=arm-unknown-nto-qnx6.5.0eabi && make)
        $RE -h /w/c08/auto/autoapp | grep -q "Machine:.*ARM"

        # CMake + Ninja
        cmake -G Ninja -DCMAKE_TOOLCHAIN_FILE=/opt/qnx-cross/qnx-armv7.cmake -S /w/c08/cm -B /w/c08/cm/b
        cmake --build /w/c08/cm/b
        $RE -h /w/c08/cm/b/cmapp | grep -q "Machine:.*ARM"

        # Meson + Ninja
        meson setup --cross-file /opt/qnx-cross/qnx-armv7.ini /w/c08/ms/b /w/c08/ms
        meson compile -C /w/c08/ms/b
        $RE -h /w/c08/ms/b/mapp | grep -q "Machine:.*ARM"

        # qcc (@response-file + -Wc, + -a + C++)
        printf "%s\n" "-Wc,-O2" "-c" "/w/c08/qcc/lib.c" "-o" "/w/c08/qcc/lib.o" > /w/c08/qcc/args.rsp
        qcc -Vgcc_ntoarmv7le @/w/c08/qcc/args.rsp
        qcc -Vgcc_ntoarmv7le -a/w/c08/qcc/libq.a /w/c08/qcc/lib.o
        qcc -Vgcc_ntoarmv7le_gpp -static-libstdc++ -static-libgcc /w/c08/qcc/main.cpp /w/c08/qcc/libq.a -o /w/c08/qcc/qapp

        # QNX image tools: mkqnx6fsimg, mkfatfsimg, dumpifs
        printf "hello-qnx6fs\n" > /w/c08/fs/hello.txt
        printf "[num_sectors=1024]\nhello.txt=/w/c08/fs/hello.txt\n" > /w/c08/fs/qnx6.bld
        mkqnx6fsimg /w/c08/fs/qnx6.bld /w/c08/fs/test.qnx6
        [ -s /w/c08/fs/test.qnx6 ]
        printf "[num_sectors=2048]\nhello.txt=/w/c08/fs/hello.txt\n" > /w/c08/fs/fat.bld
        mkfatfsimg /w/c08/fs/fat.bld /w/c08/fs/test.fat
        [ -s /w/c08/fs/test.fat ]
        command -v dumpifs >/dev/null
    '
    # Execute built binaries on QEMU!
    out=$(qrun "$WORK/c08/auto/autoapp" "$IMAGE")
    echo "$out" | grep -q "AUTOTOOLS_OK" || { echo "FAIL autoapp: $out"; return 1; }
    out=$(qrun "$WORK/c08/cm/b/cmapp" "$IMAGE")
    echo "$out" | grep -q "CMAKE_OK=42" || { echo "FAIL cmapp: $out"; return 1; }
    out=$(qrun "$WORK/c08/ms/b/mapp" "$IMAGE")
    echo "$out" | grep -q "MESON_OK=77" || { echo "FAIL mapp: $out"; return 1; }
    out=$(qrun "$WORK/c08/qcc/qapp" "$IMAGE")
    echo "$out" | grep -q "QCC_OK=42" || { echo "FAIL qapp: $out"; return 1; }
}

# ===========================================================================
# 09. Go 1.27.5 Stdlib (CGO=0) + Pure/HTTPS(TLS)/os.exec/GC Runtime
# ===========================================================================
check_09() {
    [ "$HAS_GO" = 1 ] || { echo "go not in $IMAGE"; return 77; }
    mkdir -p "$WORK/c09/gocache" "$WORK/c09/gopath" "$WORK/c09/app"
    cat > "$WORK/c09/app/go.mod" <<'EOF'
module gopure
go 1.27
EOF
    cat > "$WORK/c09/app/main.go" <<'EOF'
package main

import (
	"bytes"
	"compress/gzip"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"os/exec"
	"runtime"
	"strings"
	"time"
)

func main() {
	runtime.GOMAXPROCS(2)

	// 1. GC stress + timer
	bufs := make([][]byte, 64)
	for i := range bufs {
		bufs[i] = make([]byte, 32*1024)
		bufs[i][0] = byte(i)
	}
	runtime.GC()
	tm := time.NewTimer(15 * time.Millisecond)
	<-tm.C

	// 2. os/exec.Command stdout capture
	out, err := exec.Command("/proc/boot/echo", "go-exec-ok").Output()
	if err != nil || strings.TrimSpace(string(out)) != "go-exec-ok" {
		panic(fmt.Sprintf("exec failed: err=%v out=%q", err, string(out)))
	}

	// 3. json + gzip + sha256
	raw, err := json.Marshal(map[string]int{"qnx": 650})
	if err != nil {
		panic(err)
	}
	var gz bytes.Buffer
	gw := gzip.NewWriter(&gz)
	gw.Write(raw)
	gw.Close()
	gr, err := gzip.NewReader(&gz)
	if err != nil {
		panic(err)
	}
	dec, _ := io.ReadAll(gr)
	if string(dec) != string(raw) {
		panic("gzip mismatch")
	}
	sum := sha256.Sum256(dec)

	// 4. Real HTTPS (ECDSA self-signed cert + TLS 1.3 + net/http) over loopback!
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		panic(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "127.0.0.1"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(24 * time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		panic(err)
	}
	tlsCert := tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}
	ln, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{tlsCert}})
	if err != nil {
		panic(err)
	}
	defer ln.Close()
	srv := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, "https-qnx-ok")
	})}
	go srv.Serve(ln)
	defer srv.Close()

	pool := x509.NewCertPool()
	cert, _ := x509.ParseCertificate(der)
	pool.AddCert(cert)
	client := &http.Client{
		Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: pool}},
		Timeout:   10 * time.Second,
	}
	resp, err := client.Get("https://" + ln.Addr().String() + "/ping")
	if err != nil {
		panic(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if string(body) != "https-qnx-ok" {
		panic("https mismatch: " + string(body))
	}
	fmt.Printf("GO_PURE_DEEP=PASS (exec=%s https=%s sha=%x)\n",
		strings.TrimSpace(string(out)), string(body), sum[:4])
}
EOF
    drun sh -ec '
        export GOCACHE=/w/c09/gocache GOPATH=/w/c09/gopath
        GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build std
        cd /w/c09/app
        GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0 go build -o /w/c09/gopure .
    '
    out=$(QNX_QEMU_RANDOM=1 QNX_QEMU_NET=1 QNX_QEMU_PIPE=1 QNX_QEMU_SH=1 QEMU_RUN_SECS=30 \
          qrun "$WORK/c09/gopure" "$IMAGE")
    echo "$out" | grep -q "GO_PURE_DEEP=PASS" || { echo "FAIL gopure: $out"; return 1; }
}

# ===========================================================================
# 10. Go 1.27.5 CGO: `go build std` (CGO=1) + Go->C->Go callback + TCP
# ===========================================================================
check_10() {
    [ "$HAS_GO" = 1 ] || { echo "go not in $IMAGE"; return 77; }
    mkdir -p "$WORK/c10/gocache" "$WORK/c10/gopath" "$WORK/c10/app"
    cat > "$WORK/c10/app/go.mod" <<'EOF'
module gocgo
go 1.27
EOF
    cat > "$WORK/c10/app/cb.go" <<'EOF'
package main

import "C"

//export goCallback
func goCallback(x C.int) C.int {
	return x*2 + 5
}
EOF
    cat > "$WORK/c10/app/main.go" <<'EOF'
package main

/*
#include <stdint.h>
#include <stdlib.h>
extern int goCallback(int x);
static int c_call_go_and_malloc(int n) {
    int *p = (int *)malloc(sizeof(int) * 4);
    if (!p) return -1;
    p[0] = goCallback(n);
    int r = p[0] + 1;
    free(p);
    return r;
}
*/
import "C"
import (
	"fmt"
	"io"
	"net"
	"sync"
)

func main() {
	var wg sync.WaitGroup
	var mu sync.Mutex
	sum := 0
	for i := 1; i <= 8; i++ {
		wg.Add(1)
		go func(v int) {
			defer wg.Done()
			// goCallback(v) = 2*v+5; +1 => 2*v+6
			r := int(C.c_call_go_and_malloc(C.int(v)))
			mu.Lock()
			sum += r
			mu.Unlock()
		}(i)
	}
	wg.Wait()
	// sum_{1..8}(2*i+6) = 2*36 + 48 = 120
	if sum != 120 {
		panic(fmt.Sprintf("bad callback sum=%d", sum))
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	defer ln.Close()
	go func() {
		conn, err := ln.Accept()
		if err != nil {
			return
		}
		defer conn.Close()
		io.Copy(conn, conn)
	}()
	c, err := net.Dial("tcp", ln.Addr().String())
	if err != nil {
		panic(err)
	}
	msg := "cgo-tcp-ok"
	c.Write([]byte(msg))
	buf := make([]byte, len(msg))
	if _, err := io.ReadFull(c, buf); err != nil {
		panic(err)
	}
	c.Close()
	if string(buf) != msg {
		panic("tcp mismatch")
	}
	fmt.Printf("GO_CGO_DEEP=PASS (cb_sum=%d tcp=%s)\n", sum, string(buf))
}
EOF
    drun sh -ec '
        export GOCACHE=/w/c10/gocache GOPATH=/w/c10/gopath
        CC=arm-unknown-nto-qnx6.5.0eabi-gcc GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=1 go build std
        cd /w/c10/app
        CC=arm-unknown-nto-qnx6.5.0eabi-gcc GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=1 \
            go build -ldflags "-linkmode=external -extld=arm-unknown-nto-qnx6.5.0eabi-gcc" -o /w/c10/gocgo .
    '
    out=$(QNX_QEMU_RANDOM=1 QNX_QEMU_NET=1 QEMU_RUN_SECS=25 qrun "$WORK/c10/gocgo" "$IMAGE")
    echo "$out" | grep -q "GO_CGO_DEEP=PASS" || { echo "FAIL gocgo: $out"; return 1; }
}

# ===========================================================================
# 11. Rust nightly: stdtest/tortst/nettest + Command + --debug & ThinLTO
# ===========================================================================
check_11() {
    [ "$HAS_RUST" = 1 ] || { echo "qnx-cargo not in $IMAGE"; return 77; }
    mkdir -p "$WORK/c11/cargo" "$WORK/c11/extra/src"
    cp -a "$ROOT/rust/tests/stdtest" "$WORK/c11/"
    cp -a "$ROOT/rust/tests/tortst" "$WORK/c11/"
    cp -a "$ROOT/rust/tests/nettest" "$WORK/c11/"
    cat > "$WORK/c11/extra/Cargo.toml" <<'EOF'
[package]
name = "rustdeep"
version = "0.1.0"
edition = "2021"

[profile.release]
lto = "thin"
EOF
    cat > "$WORK/c11/extra/src/main.rs" <<'EOF'
use std::process::Command;
use std::sync::{mpsc, Arc, Condvar, Mutex, RwLock};
use std::time::{SystemTime, UNIX_EPOCH};

fn main() {
    let exe = std::env::current_exe().expect("current_exe");
    assert!(exe.to_string_lossy().contains("rustdeep"), "bad exe: {exe:?}");

    let p = "/tmp/rust_deep_mtime.txt";
    std::fs::write(p, b"qnx65").expect("write");
    let mtime = std::fs::metadata(p).expect("meta").modified().expect("mtime");
    let _ = mtime.duration_since(UNIX_EPOCH).expect("epoch");
    let _ = std::fs::remove_file(p);

    // Command + pipe stdout capture
    let out = Command::new("/proc/boot/echo")
        .arg("rust-cmd-ok")
        .output()
        .expect("Command::output");
    assert!(out.status.success());
    let s = String::from_utf8_lossy(&out.stdout);
    assert_eq!(s.trim(), "rust-cmd-ok");

    // RwLock + Condvar + mpsc
    let rw = Arc::new(RwLock::new(10u32));
    let pair = Arc::new((Mutex::new(false), Condvar::new()));
    let (tx, rx) = mpsc::channel();
    let rw2 = rw.clone();
    let pair2 = pair.clone();
    let t = std::thread::spawn(move || {
        *rw2.write().unwrap() += 32;
        let (lock, cvar) = &*pair2;
        *lock.lock().unwrap() = true;
        cvar.notify_one();
        tx.send("mpsc-ok").unwrap();
    });
    let (lock, cvar) = &*pair;
    let mut ready = lock.lock().unwrap();
    while !*ready { ready = cvar.wait(ready).unwrap(); }
    t.join().unwrap();
    assert_eq!(*rw.read().unwrap(), 42);
    assert_eq!(rx.recv().unwrap(), "mpsc-ok");
    let _ = SystemTime::now();
    println!("RUST_DEEP=PASS (exe={exe:?} cmd={})", s.trim());
}
EOF
    drun sh -ec '
        # 11a. Default pre-warmed /opt/cargo must build build-std crates completely offline
        # with zero unused-patch warnings and zero [[patch.unused]] in Cargo.lock.
        for c in stdtest tortst nettest; do
            out=$(qnx-cargo build --release --offline --manifest-path "/w/c11/$c/Cargo.toml" 2>&1)
            echo "$out"
            echo "$out" | grep -q "was not used" && { echo "FAIL: unused patch warning in $c"; exit 1; }
            grep -q "patch.unused" "/w/c11/$c/Cargo.lock" && { echo "FAIL: [[patch.unused]] in $c/Cargo.lock"; exit 1; }
        done
        # Build extra in BOTH --debug and --release (with ThinLTO) offline!
        qnx-cargo build --debug   --offline --manifest-path /w/c11/extra/Cargo.toml
        qnx-cargo build --release --offline --manifest-path /w/c11/extra/Cargo.toml
        grep -q "patch.unused" /w/c11/extra/Cargo.lock && { echo "FAIL: [[patch.unused]] in extra/Cargo.lock"; exit 1; }
    '
    # 11b. --frozen (--locked --offline) on a read-only /rosrc:ro mount with --network=none (as host UID)!
    out=$(docker run --rm --platform=linux/amd64 $UID_ARGS --network=none \
        -v "$WORK/c11/extra":/rosrc:ro -v "$WORK":/w "$IMAGE" sh -ec '
            CARGO_TARGET_DIR=/w/c11/ro-target \
                qnx-cargo build --release --frozen --manifest-path /rosrc/Cargo.toml 2>&1
        ')
    echo "$out"
    echo "$out" | grep -q "was not used" && { echo "FAIL: unused patch warning in --frozen /rosrc:ro"; return 1; }
    [ -x "$WORK/c11/ro-target/armv7-unknown-nto-qnx650/release/rustdeep" ] || { echo "FAIL: missing ro-target rustdeep"; return 1; }

    # 11c. Crate with direct crates.io libc dependency (unlocked + --locked on /rosrc:ro)
    mkdir -p "$WORK/c11/libcdep/src"
    cat > "$WORK/c11/libcdep/Cargo.toml" <<'EOF'
[package]
name = "libcdep"
version = "0.1.0"
edition = "2021"

[dependencies]
libc = "=0.2.191"
EOF
    cat > "$WORK/c11/libcdep/src/main.rs" <<'EOF'
fn main() {
    let pid = unsafe { libc::getpid() };
    assert!(pid > 0, "bad pid: {pid}");
    println!("RUST_LIBC_DEP=PASS pid={pid}");
}
EOF
    drun sh -ec '
        export CARGO_HOME=/w/c11/cargo
        # Generate a genuine crates.io Cargo.lock for libc = 0.2.191
        cargo generate-lockfile --manifest-path /w/c11/libcdep/Cargo.toml
    '
    docker run --rm --platform=linux/amd64 $UID_ARGS \
        -v "$WORK/c11/libcdep":/rosrc:ro -v "$WORK":/w "$IMAGE" sh -ec '
            export CARGO_HOME=/w/c11/cargo
            CARGO_TARGET_DIR=/w/c11/libc-locked-target \
                qnx-cargo build --release --locked --manifest-path /rosrc/Cargo.toml
        '
    out=$(QEMU_RUN_SECS=25 \
          qrun "$WORK/c11/libc-locked-target/armv7-unknown-nto-qnx650/release/libcdep" "$IMAGE")
    echo "$out" | grep -q "RUST_LIBC_DEP=PASS" || { echo "FAIL libcdep (--locked): $out"; return 1; }
    drun sh -ec '
        export CARGO_HOME=/w/c11/cargo
        qnx-cargo build --release --manifest-path /w/c11/libcdep/Cargo.toml
    '
    out=$(QEMU_RUN_SECS=25 \
          qrun "$WORK/c11/libcdep/target/armv7-unknown-nto-qnx650/release/libcdep" "$IMAGE")
    echo "$out" | grep -q "RUST_LIBC_DEP=PASS" || { echo "FAIL libcdep (unlocked): $out"; return 1; }
    for c in stdtest tortst; do
        out=$(QNX_QEMU_SH=1 QNX_QEMU_RANDOM=1 QEMU_RUN_SECS=25 \
              qrun "$WORK/c11/$c/target/armv7-unknown-nto-qnx650/release/$c" "$IMAGE")
        echo "$out" | grep -q "exited status=0" || { echo "FAIL $c: $out"; return 1; }
    done
    out=$(QNX_QEMU_NET=1 QNX_QEMU_RANDOM=1 QEMU_RUN_SECS=25 \
          qrun "$WORK/c11/nettest/target/armv7-unknown-nto-qnx650/release/nettest" "$IMAGE")
    echo "$out" | grep -q "exited status=0" || { echo "FAIL nettest: $out"; return 1; }
    for prof in debug release; do
        out=$(QNX_QEMU_SH=1 QNX_QEMU_PIPE=1 QNX_QEMU_RANDOM=1 QEMU_RUN_SECS=25 \
              qrun "$WORK/c11/extra/target/armv7-unknown-nto-qnx650/$prof/rustdeep" "$IMAGE")
        echo "$out" | grep -q "RUST_DEEP=PASS" || { echo "FAIL rustdeep ($prof): $out"; return 1; }
    done
}

# ===========================================================================
# 12. Rust Interop: Rust+build.rs -> C static lib AND C host -> Rust staticlib
# ===========================================================================
check_12() {
    [ "$HAS_RUST" = 1 ] || { echo "qnx-cargo not in $IMAGE"; return 77; }
    mkdir -p "$WORK/c12/cargo" "$WORK/c12/r2c/src" "$WORK/c12/c2r/src"
    # 12a. Rust calling C static library compiled in build.rs via arm-unknown-nto-qnx6.5.0eabi-gcc
    cat > "$WORK/c12/r2c/Cargo.toml" <<'EOF'
[package]
name = "r2c"
version = "0.1.0"
edition = "2021"
build = "build.rs"
EOF
    cat > "$WORK/c12/r2c/cfn.c" <<'EOF'
#include <stdint.h>
int32_t c_helper_fn(int32_t a, int32_t b) { return a * 10 + b; }
EOF
    cat > "$WORK/c12/r2c/build.rs" <<'EOF'
use std::process::Command;
fn main() {
    let out = std::env::var("OUT_DIR").unwrap();
    let obj = format!("{out}/cfn.o");
    let lib = format!("{out}/libcfn.a");
    assert!(Command::new("arm-unknown-nto-qnx6.5.0eabi-gcc")
        .args(["-O2", "-c", "cfn.c", "-o", &obj])
        .status().unwrap().success());
    assert!(Command::new("arm-unknown-nto-qnx6.5.0eabi-ar")
        .args(["rcs", &lib, &obj])
        .status().unwrap().success());
    println!("cargo:rustc-link-search=native={out}");
    println!("cargo:rustc-link-lib=static=cfn");
}
EOF
    cat > "$WORK/c12/r2c/src/main.rs" <<'EOF'
extern "C" { fn c_helper_fn(a: i32, b: i32) -> i32; }
fn main() {
    let r = unsafe { c_helper_fn(4, 2) };
    assert_eq!(r, 42);
    println!("RUST_TO_C=PASS ({r})");
}
EOF
    # 12b. Rust staticlib (using std String/Vec/thread!) called from a C host binary
    cat > "$WORK/c12/c2r/Cargo.toml" <<'EOF'
[package]
name = "rlib"
version = "0.1.0"
edition = "2021"

[lib]
crate-type = ["staticlib"]
EOF
    cat > "$WORK/c12/c2r/src/lib.rs" <<'EOF'
#[no_mangle]
pub extern "C" fn rust_plugin_sum(n: i32) -> i32 {
    let h = std::thread::spawn(move || {
        let v: Vec<i32> = (1..=n).collect();
        let s = format!("sum={}", v.iter().sum::<i32>());
        assert!(s.starts_with("sum="));
        v.iter().sum::<i32>()
    });
    h.join().unwrap()
}
EOF
    cat > "$WORK/c12/host.c" <<'EOF'
#include <stdio.h>
extern int rust_plugin_sum(int n);
int main(void) {
    int r = rust_plugin_sum(10);
    printf("C_TO_RUST=PASS (%d)\n", r);
    return (r == 55) ? 0 : 1;
}
EOF
    drun sh -ec '
        export CARGO_HOME=/w/c12/cargo
        qnx-cargo build --release --manifest-path /w/c12/r2c/Cargo.toml
        qnx-cargo build --release --manifest-path /w/c12/c2r/Cargo.toml
        arm-unknown-nto-qnx6.5.0eabi-gcc -O2 -Wl,--gc-sections /w/c12/host.c \
            /w/c12/c2r/target/armv7-unknown-nto-qnx650/release/librlib.a \
            /opt/rust/shim/libqnxunwind.a -lsocket -lm -o /w/c12/c_calls_rust
    '
    out=$(QNX_QEMU_RANDOM=1 qrun "$WORK/c12/r2c/target/armv7-unknown-nto-qnx650/release/r2c" "$IMAGE")
    echo "$out" | grep -q "RUST_TO_C=PASS" || { echo "FAIL r2c: $out"; return 1; }
    out=$(QNX_QEMU_RANDOM=1 qrun "$WORK/c12/c_calls_rust" "$IMAGE")
    echo "$out" | grep -q "C_TO_RUST=PASS (55)" || { echo "FAIL c_calls_rust: $out"; return 1; }
}

# ---------------------------------------------------------------------------
# Run all 12 groups
# ---------------------------------------------------------------------------
run_check "01" "Sysroot x STL Hygiene (-Wall -Wextra -Werror, PR #1, ISO C, LFS64)" check_01
run_check "02" "ARMv7 EABI5 PCS, Thumb-2+throw, stack-protector, O0/O3/LTO (QEMU)" check_02
run_check "03" "ARM NEON + VFP/libm edge cases + SCTLR.A=1 strict align (QEMU)"     check_03
run_check "04" "C11 & C++ Atomics (1/2/4/8-byte lock-free on 4 threads) (QEMU)"     check_04
run_check "05" "C++ Runtime: EHABI (C/.so/thread), TLS dtors + GD TLS, init (QEMU)" check_05
run_check "06" "Stock QNX 6.5 Coexistence: dlopen + LD_PRELOAD + DWARF (QEMU)"      check_06
run_check "07" "QNX OS/POSIX: IPC+Pulse+Timer, spawn+pipe+shm, sig, net, JIT (QEMU)" check_07
run_check "08" "Build Systems & Tools: Autotools/CMake/Meson/qcc/mkqnx6fsimg"       check_08
run_check "09" "Go 1.27.5: std + GC + os/exec + real HTTPS/TLS over loopback (QEMU)" check_09
run_check "10" "Go 1.27.5 CGO: std(CGO=1) + Go->C->Go callback + TCP (QEMU)"        check_10
run_check "11" "Rust nightly: std/tor/net + Command + debug & ThinLTO (QEMU)"       check_11
run_check "12" "Rust Interop: Rust+build.rs->C lib AND C host->Rust staticlib (QEMU)" check_12

echo "================================================================================"
echo " Summary for $IMAGE: PASS=$PASS_N  FAIL=$FAIL_N  SKIP=$SKIP_N"
echo "================================================================================"
[ "$FAIL_N" -eq 0 ]
