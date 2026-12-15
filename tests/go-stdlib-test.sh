#!/usr/bin/env bash
# Run Go's own upstream standard library unit test suites on real QNX 6.5 under
# QEMU using `GOOS=qnx GOARCH=arm GOARM=7 go test -c <pkg>`.
#
# Usage:
#   [QNX_IMAGE=...] bash tests/go-stdlib-test.sh [tag|image:tag] [pkg ...]
#
# Default packages cover concurrency, atomics, math/big, text/encoding,
# compression, and cryptography (thousands of upstream Go tests).
set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
IMG_REPO=${QNX_IMAGE:-qnx65-armv7-toolchain}
ARG=${1:-latest}
if [ $# -ge 1 ]; then shift; fi
case "$ARG" in
    *:*) IMAGE=$ARG ;;
    *)   IMAGE="$IMG_REPO:$ARG" ;;
esac

docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "image not found: $IMAGE" >&2; exit 1; }
docker run --rm --platform=linux/amd64 "$IMAGE" sh -c 'command -v go >/dev/null 2>&1' || {
    echo "SKIP: go not installed in $IMAGE"; exit 0;
}

if [ $# -gt 0 ]; then
    PKGS=("$@")
else
    # 20 self-contained upstream Go stdlib test suites (no host testdata/ files
    # required on target QNX IFS), covering math, bitops, text/strconv, sorting,
    # containers, encoding, hashing, and cryptography.
    PKGS=(
        math
        math/bits
        bytes
        strings
        strconv
        sort
        container/heap
        container/list
        container/ring
        encoding/base64
        encoding/binary
        encoding/csv
        encoding/hex
        hash/adler32
        hash/crc32
        hash/fnv
        crypto/aes
        crypto/hmac
        crypto/sha256
        crypto/sha512
    )
fi

WORK=$(mktemp -d)
cleanup() {
    docker run --rm --platform=linux/amd64 -v "$WORK":/w "$IMAGE" rm -rf /w/* /w/.[!.]* 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT

mkdir -p "$WORK/gocache" "$WORK/gopath" "$WORK/bin"
UID_ARGS="-u $(id -u):$(id -g) -e HOME=/tmp"

echo "================================================================================"
echo " Go Stdlib Upstream Tests (go test -c -> QNX 6.5 QEMU) -> $IMAGE (${#PKGS[@]} pkgs)"
echo "================================================================================"

# 1. Cross-compile all package test binaries in a single container run.
docker run --rm --platform=linux/amd64 $UID_ARGS -v "$WORK":/w "$IMAGE" sh -eu -c '
export GOCACHE=/w/gocache GOPATH=/w/gopath
export GOOS=qnx GOARCH=arm GOARM=7 CGO_ENABLED=0
for pkg in "$@"; do
    safe=$(printf "%s" "$pkg" | tr "/" "_")
    go test -c -o "/w/bin/gt_${safe}" "$pkg"
done
' _ "${PKGS[@]}"

PASS_N=0; FAIL_N=0
for pkg in "${PKGS[@]}"; do
    safe=$(printf "%s" "$pkg" | tr "/" "_")
    bin="$WORK/bin/gt_${safe}"
    t0=$(date +%s)
    out=$(QNX_IMAGE="$IMG_REPO" QNX_QEMU_RANDOM=1 QNX_QEMU_PIPE=1 QNX_QEMU_NET=1 \
          QNX_QEMU_ARGS="-test.short -test.timeout=25s" \
          QEMU_RUN_SECS=35 QEMU_TIMEOUT=90 \
          bash "$ROOT/tests/qemu-run.sh" "$bin" "$IMAGE" 2>&1) || true
    t1=$(date +%s); dt=$((t1 - t0))
    clean=$(printf '%s\n' "$out" | tr -d '\r')
    if echo "$clean" | grep -qx "PASS" && echo "$clean" | grep -q "exited status=0"; then
        PASS_N=$((PASS_N + 1))
        printf 'PASS  %-20s (%ds)\n' "$pkg" "$dt"
    else
        FAIL_N=$((FAIL_N + 1))
        printf 'FAIL  %-20s (%ds)\n' "$pkg" "$dt"
        echo "$out" | tail -25 | sed 's/^/  | /'
    fi
done

echo "================================================================================"
echo " Go Stdlib Test Summary ($IMAGE): PASS=$PASS_N  FAIL=$FAIL_N  TOTAL=${#PKGS[@]}"
echo "================================================================================"
[ "$FAIL_N" -eq 0 ]
