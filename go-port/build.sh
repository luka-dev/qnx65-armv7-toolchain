#!/usr/bin/env bash
# Build the GOOS=qnx GOARCH=arm Go toolchain from a vanilla upstream Go source
# tarball + the clean overlay/patch port in go-port/.
#
#   build.sh <go-src.tar.gz> <go-bootstrap.tar.gz> <install-dir>
#
# Upgrading to a newer Go release:
#   1. Bump GO_VER / GO_SRC_SHA256 / GO_BOOTSTRAP_SHA256 in Dockerfile.
#   2. Refresh go-port/patches/qnx.patch if any hunk shifts.
set -euo pipefail

SRC_TAR=${1:?usage: build.sh <go-src.tar.gz> <go-bootstrap.tar.gz> <install-dir>}
BOOT_TAR=${2:?missing bootstrap tarball}
DEST=${3:?missing install dir}
PORT="$(cd "$(dirname "$0")" && pwd)"

rm -rf "$DEST" /tmp/go-boot
mkdir -p "$DEST" /tmp/go-boot

echo ">> extracting upstream Go source into $DEST"
tar -C "$DEST" --strip-components=1 -xzf "$SRC_TAR"

echo ">> extracting Go bootstrap toolchain"
tar -C /tmp/go-boot --strip-components=1 -xzf "$BOOT_TAR"

echo ">> applying QNX overlay files (32 *qnx* files)"
cp -a "$PORT/overlay/." "$DEST/"

echo ">> applying QNX upstream patch"
patch -p1 -d "$DEST" -i "$PORT/patches/qnx.patch"

echo ">> registering IsQnx = 0 in all non-qnx internal/goos/zgoos_*.go"
for f in "$DEST"/src/internal/goos/zgoos_*.go; do
    [ "$(basename "$f")" = "zgoos_qnx.go" ] && continue
    grep -q 'IsQnx' "$f" && continue
    # Insert `const IsQnx = 0` in alphabetical order after IsPlan9 (or append).
    if grep -q 'const IsPlan9 ' "$f"; then
        sed -i '/^const IsPlan9 /a const IsQnx = 0' "$f"
    else
        printf '\nconst IsQnx = 0\n' >> "$f"
    fi
done

echo ">> building Go toolchain via make.bash"
cd "$DEST/src"
GOROOT="$DEST" GOROOT_BOOTSTRAP=/tmp/go-boot GOTOOLCHAIN=local CGO_ENABLED=0 ./make.bash

rm -rf /tmp/go-boot "$DEST/pkg/obj"
"$DEST/bin/go" version
