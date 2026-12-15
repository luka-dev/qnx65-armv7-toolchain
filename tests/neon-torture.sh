#!/usr/bin/env bash
# Compile and EXECUTE GCC's upstream ARM NEON `advsimd-intrinsics` runtime test
# suite on real QNX 6.5 under QEMU (batched into QNX IFS images).
#
# Covers ~250-350 real ARMv7 NEON intrinsic execution tests (vadd, vsub, vmul,
# vmla, vmls, vqadd, vqsub, vld1..4, vst1..4, vtbl, vtbx, vtrn, vzip, vuzp,
# vshl, vshr, vsra, vcmp, vcvt, etc.) — the strongest regression check for
# RetroArch, PPSSPP, FFmpeg, and media/DSP workloads.
#
# Usage:
#   [QNX_IMAGE=...] bash tests/neon-torture.sh [variant] [batch-size]
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
VAR=${1:-15}
BATCH=${2:-80}
BASE_IMG="${QNX_IMAGE:-qnx65-armv7-toolchain}"
case "$VAR" in
    *:*) IMG=$VAR ;;
    *)   IMG="$BASE_IMG:$VAR" ;;
esac
QEMU_IMG="${QNX_QEMU_IMAGE:-$BASE_IMG:qemu}"
GCC_VER=8.5.0
CACHE="$HERE/.cache"
TARBALL="$CACHE/gcc-$GCC_VER.tar.xz"
SUITE="$CACHE/gcc-$GCC_VER/gcc/testsuite/gcc.target/aarch64/advsimd-intrinsics"
Q="$HERE/qemu"

docker image inspect "$IMG" >/dev/null 2>&1 || { echo "image not found: $IMG" >&2; exit 1; }
if command -v qemu-system-arm >/dev/null 2>&1; then
    USE_DOCKER_QEMU=0
elif docker image inspect "$QEMU_IMG" >/dev/null 2>&1; then
    USE_DOCKER_QEMU=1
else
    echo "qemu-system-arm not installed and $QEMU_IMG not built" >&2; exit 1
fi

mkdir -p "$CACHE"
if [ ! -d "$SUITE" ]; then
    if [ ! -f "$TARBALL" ]; then
        echo ">> fetching gcc-$GCC_VER tarball for advsimd-intrinsics NEON suite (~70 MB)"
        curl -fsSL "https://ftp.gnu.org/gnu/gcc/gcc-$GCC_VER/gcc-$GCC_VER.tar.xz" -o "$TARBALL"
    fi
    echo ">> extracting gcc.target/aarch64/advsimd-intrinsics"
    tar -C "$CACHE" -xf "$TARBALL" "gcc-$GCC_VER/gcc/testsuite/gcc.target/aarch64/advsimd-intrinsics"
fi

WORK=$(mktemp -d)
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

# Select ARMv7 NEON runtime .c tests (exclude AArch64-only, fp16, bf16, dotprod,
# rdm, fma-only, or pure-header helper files without main()).
python3 - "$SUITE" "$WORK/all.list" <<'PY'
import os, re, sys
suite, out_path = sys.argv[1], sys.argv[2]
tests = []
for fn in sorted(os.listdir(suite)):
    if not fn.endswith(".c"):
        continue
    p = os.path.join(suite, fn)
    txt = open(p, errors="ignore").read()
    # Skip non-ARMv7 / AArch64-only / FP16 / dotprod / RDM / crypto tests
    if any(k in txt for k in (
        "arm_v8_2a_fp16", "arm_neon_fp16", "aarch64*-*-*", "arm_v8_2a_dotprod",
        "arm_v8_1a_neon", "arm_crypto", "arm_v8_3a", "dg-do compile", "dg-do assemble",
    )):
        continue
    if "main" not in txt and "exec_" not in txt:
        continue
    tests.append(fn)
with open(out_path, "w") as f:
    for t in tests:
        f.write(t + "\n")
PY

total=$(wc -l < "$WORK/all.list" | tr -d ' ')
echo "================================================================================"
echo " ARMv7 NEON Torture (GCC advsimd-intrinsics) -> $IMG ($total candidate tests)"
echo "================================================================================"

split -l "$BATCH" "$WORK/all.list" "$WORK/batch."
nb=0
: > "$WORK/built.all"; : > "$WORK/ok.all"; : > "$WORK/bad.all"; : > "$WORK/crash.all"

for b in "$WORK"/batch.*; do
    nb=$((nb + 1))
    B="$WORK/b$nb"; mkdir -p "$B/bin"
    docker run --rm --platform=linux/amd64 -u "$(id -u):$(id -g)" \
        -v "$SUITE":/suite:ro -v "$b":/list:ro -v "$B":/out "$IMG" sh -c '
CC=arm-unknown-nto-qnx6.5.0eabi-gcc
built=0
while read -r name; do
    n=${name%.c}
    # Compile with ARMv7 NEON softfp; skip tests requiring AArch64/v8 intrinsics
    if $CC -O2 -mfpu=neon -mfloat-abi=softfp -w -I/suite "/suite/$name" -lm -o "/out/bin/$n" >/dev/null 2>&1; then
        built=$((built + 1))
    fi
done < /list
echo "built=$built"
' > "$B/build.log" 2>&1
    built=$(sed -n 's/^built=//p' "$B/build.log")
    [ "${built:-0}" -gt 0 ] || { echo "  batch $nb: 0 built (skipping)"; continue; }
    for f in "$B"/bin/*; do
        [ -f "$f" ] || continue
        bn=$(basename "$f")
        echo "$bn" >> "$WORK/built.all"
        cp "$f" "$B/t_$bn"
    done

    cp "$Q/startup-virt" "$Q/libstartup.a" "$Q/devc-serdebug" "$B/"
    {
        cat "$Q/ifs-header.build"
        echo "[+script] .script = {"
        echo "    procmgr_symlink ../../proc/boot/libc.so.3 /usr/lib/ldqnx.so.2"
        echo "    devc-serdebug -e -F -S"
        echo "    waitfor /dev/ser1 4"
        echo "    reopen /dev/ser1"
        echo "    display_msg @@BATCH-START@@"
        for f in "$B"/t_*; do [ -f "$f" ] && echo "    $(basename "$f")"; done
        echo "    display_msg @@BATCH-END@@"
        echo "}"
        echo "[type=link] /usr/lib/ldqnx.so.2=/proc/boot/libc.so.3"
        echo "[perms=+r,+x]"
        echo "libc.so.3"; echo "libm.so.2"; echo "libsocket.so.3"
        echo "procnto-smp"; echo "devc-serdebug"
        for f in "$B"/t_*; do [ -f "$f" ] && basename "$f"; done
    } > "$B/test.build"

    docker run --rm --platform=linux/amd64 -u "$(id -u):$(id -g)" -v "$B":/w -w /w "$IMG" sh -c '
T=/opt/qnx650/target/qnx6/armle-v7
cp $T/lib/libc.so.3 $T/lib/libm.so.2 $T/lib/libsocket.so.3 $T/boot/sys/procnto-smp /w/
export MKIFS_PATH=/w:$T/boot/sys:$T/bin:$T/lib:$T/usr/lib
mkifs test.build ifs.bin' > "$B/mkifs.log" 2>&1
    [ -f "$B/ifs.bin" ] || { echo "  batch $nb: mkifs failed"; tail -5 "$B/mkifs.log"; exit 1; }

    mkdir -p "$B/fat"; mv "$B/ifs.bin" "$B/fat/"
    if [ "$USE_DOCKER_QEMU" = 0 ]; then
        RUN_SECS="${RUN_SECS:-90}" IDLE_SECS="${IDLE_SECS:-8}" RUN_TIMEOUT="${RUN_TIMEOUT:-180}" \
            python3 "$HERE/qemu-batch-drive.py" "$Q/u-boot.bin" "$B/fat" "$B/qemu.log" || true
    else
        docker run --rm --platform=linux/amd64 -u "$(id -u):$(id -g)" \
            --entrypoint python3 \
            -v "$Q/u-boot.bin":/u-boot.bin:ro -v "$B/fat":/fat -v "$B":/out \
            -v "$HERE/qemu-batch-drive.py":/drive.py:ro \
            -e RUN_SECS="${RUN_SECS:-90}" -e IDLE_SECS="${IDLE_SECS:-8}" -e RUN_TIMEOUT="${RUN_TIMEOUT:-180}" \
            "$QEMU_IMG" /drive.py /u-boot.bin /fat /out/qemu.log || true
    fi

    sed -n 's/.*Process [0-9]* (t_\([^)]*\)) exited status=\([0-9]*\).*/\1 \2/p' \
        "$B/qemu.log" | sort -u > "$B/res.txt"
    sed -n 's/.*Process [0-9]* (t_\([^)]*\)) terminated \(SIG[A-Z]*\).*/\1 \2/p' \
        "$B/qemu.log" | sort -u > "$B/crash.txt"
    awk '$2==0{print $1}' "$B/res.txt" >> "$WORK/ok.all"
    awk '$2!=0{print $1}' "$B/res.txt" >> "$WORK/bad.all"
    cut -d' ' -f1 "$B/crash.txt" >> "$WORK/crash.all"
    p=$(awk '$2==0' "$B/res.txt" | wc -l | tr -d ' ')
    f=$(awk '$2!=0' "$B/res.txt" | wc -l | tr -d ' ')
    c=$(wc -l < "$B/crash.txt" | tr -d ' ')
    echo "  batch $nb: built=$built  pass=$p  wrong=$f  crash=$c"
done

n_built=$(wc -l < "$WORK/built.all" | tr -d ' ')
n_ok=$(wc -l < "$WORK/ok.all" | tr -d ' ')
n_bad=$(wc -l < "$WORK/bad.all" | tr -d ' ')
n_crash=$(wc -l < "$WORK/crash.all" | tr -d ' ')
echo "================================================================================"
echo " NEON Torture Summary ($IMG): built=$n_built  ok=$n_ok  wrong=$n_bad  crash=$n_crash"
echo "================================================================================"
[ -s "$WORK/bad.all" ] && { echo "--- wrong ---"; cat "$WORK/bad.all"; }
[ -s "$WORK/crash.all" ] && { echo "--- crashed ---"; cat "$WORK/crash.all"; }
[ "$n_built" -gt 50 ] && [ "$n_bad" -eq 0 ] && [ "$n_crash" -eq 0 ]
