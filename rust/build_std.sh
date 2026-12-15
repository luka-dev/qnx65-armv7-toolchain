#!/usr/bin/env bash
# One-command FULL-std cross-build for QNX 6.5 armv7 (executable), in-image.
#   cargo build-std -> link with the in-image QNX gcc via qnx-cc.
# Usage: build-std <crate-dir> [extra cargo build args...]
set -euo pipefail
export PATH="${CARGO_HOME:-$HOME/.cargo}/bin:/opt/qnx650/host/linux/x86/usr/bin:$PATH"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CRATE="$(cd "${1:?usage: build-std <crate-dir> [cargo args...]}" && pwd)"
shift
( cd "$CRATE" && "$HERE/qnx-cargo" build --release "$@" )
BIN="$CRATE/target/armv7-unknown-nto-qnx650/release/$(basename "$CRATE")"
if [ -f "$BIN" ]; then
  echo "OK -> $BIN"
  arm-unknown-nto-qnx6.5.0eabi-readelf -hA "$BIN" 2>/dev/null | \
    grep -iE 'Type:|Machine:|CPU_arch:|FP_arch|Tag_ABI_align' | head || true
fi
