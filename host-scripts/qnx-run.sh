#!/bin/sh
# Run the QNX 6.5 / armle-v7 polyglot cross-toolchain on the current directory:
# mounts cwd as /src inside the toolchain image and runs the command there.
#
# Tags (one tag per image):
#   :latest   GCC 15.3 + binutils 2.47 + Go + Rust (default modern stack)
#   :15       GCC 15.3 + binutils 2.47 (C23 / C++23 / LTO)
#   :go       :15 + Go GOOS=qnx
#   :rust     :15 + Rust full-std
#   :8.5      GCC 8.5.0 + binutils 2.47 (compat C/C++17 for mib2q emu / legacy)
#   :qemu     lightweight qemu-system-arm runner
#
# Usage:
#   ./qnx-run.sh                                          # interactive shell
#   ./qnx-run.sh arm-unknown-nto-qnx6.5.0eabi-g++ ...     # run in :latest
#   ./qnx-run.sh -V8.5 arm-unknown-nto-qnx6.5.0eabi-g++   # run in :8.5 compat
#   ./qnx-run.sh build [latest|15|go|rust|8.5|qemu]       # (re)build a tag
#
# Env:
#   QNX_IMAGE     image repo name (default: qnx65-armv7-toolchain)
#   QNX_VARIANT   default tag if -V is omitted
#   QNX_HOST_UID  set to 1 to run with host uid:gid (avoids root-owned outputs)
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
CTX="$(cd "$SCRIPT_DIR/.." && pwd)"
# shellcheck source=_qnx-image.sh
. "$SCRIPT_DIR/_qnx-image.sh"

IMG="$QNX_IMG_REPO"
PLAT="$QNX_PLAT"

build() {
    spec=${1:-latest}
    case "$spec" in
        latest) stage=full ;;
        15)     stage=base-env ;;
        go)     stage=with-go ;;
        rust)   stage=with-rust ;;
        8.5)    stage=env-8.5 ;;
        qemu)   stage=qemu-runner ;;
        *)
            echo "unknown tag '$spec' (supported: latest, 15, go, rust, 8.5, qemu)" >&2
            return 1 ;;
    esac
    docker build --platform="$PLAT" --target "$stage" -t "$IMG:$spec" "$CTX"
}

if [ "${1:-}" = "build" ]; then shift; build "${1:-}"; exit $?; fi

TAG="${QNX_VARIANT:-}"
case "${1:-}" in
    -V*) TAG=${1#-V}; shift ;;
esac

if [ -z "$TAG" ]; then
    if ! qnx_resolve_image ""; then
        build latest || exit 1
        QNX_IMG_REF="$IMG:latest"
    fi
else
    qnx_resolve_image "$TAG" || exit 1
fi

if [ $# -eq 0 ]; then set -- bash; TTY=-it; else TTY=; fi
if [ "${QNX_HOST_UID:-0}" = "1" ]; then
    exec docker run --rm $TTY --platform="$PLAT" \
        -u "$(id -u):$(id -g)" -e HOME=/tmp \
        -v "$PWD":/src "$QNX_IMG_REF" "$@"
fi
exec docker run --rm $TTY --platform="$PLAT" -v "$PWD":/src "$QNX_IMG_REF" "$@"
