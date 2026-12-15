#!/bin/sh
# Build a QNX IFS boot image with mkifs inside the toolchain container.
#
#   ./qnx-mkifs.sh [-V<tag>] <build-file> <output.bin> [extra mkifs args...]
#
# Mounts tools/ at runtime so the current qcc shim is always used without
# rebuilding the image.
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=_qnx-image.sh
. "$SCRIPT_DIR/_qnx-image.sh"

TAG="${QNX_VARIANT:-}"
case "${1:-}" in -V*) TAG=${1#-V}; shift ;; esac

[ $# -ge 2 ] || { echo "usage: $(basename "$0") [-V<tag>] <build-file> <output.bin> [mkifs args...]" >&2; exit 2; }
BUILD=$1; OUT=$2; shift 2

qnx_resolve_image "$TAG" || exit 1

if [ "${QNX_HOST_UID:-0}" = "1" ]; then
    exec docker run --rm --platform="$QNX_PLAT" \
        -u "$(id -u):$(id -g)" -e HOME=/tmp \
        -v "$PWD":/src -v "$REPO/tools":/opt/tools \
        "$QNX_IMG_REF" sh -ec 'cd /src && b=$1 o=$2; shift 2; mkifs "$@" "$b" "$o" && ls -l "$o"' _ "$BUILD" "$OUT" "$@"
fi
exec docker run --rm --platform="$QNX_PLAT" \
    -v "$PWD":/src -v "$REPO/tools":/opt/tools \
    "$QNX_IMG_REF" sh -ec 'cd /src && b=$1 o=$2; shift 2; mkifs "$@" "$b" "$o" && ls -l "$o"' _ "$BUILD" "$OUT" "$@"
