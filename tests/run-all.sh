#!/usr/bin/env bash
# Unified test-suite runner for qnx65-armv7-toolchain.
#
#   tests/run-all.sh [quick|full|heavy]
#
# Tiers:
#   quick (~45s):  qnx-selftest.sh --runtime (:latest, :8.5) + vfp-runtime.sh
#   full  (~4m):   quick + platform-audit.sh (12 groups) + emulator-audit.sh
#                  (7 groups) + go-stdlib-test.sh (15 upstream Go stdlib suites)
#   heavy (~15m):  full + neon-torture.sh (GCC advsimd-intrinsics in QEMU) +
#                  c-torture.sh (1507 C tests) + runtime.sh (executed in QEMU) +
#                  libstdcxx.sh (7198 C++ tests) + asm-ab.sh (gas 2.19 vs 2.47)
#
# Respects QNX_IMAGE (default: qnx65-armv7-toolchain).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
MODE=${1:-full}
export QNX_IMAGE=${QNX_IMAGE:-qnx65-armv7-toolchain}

banner() {
    echo
    echo "################################################################################"
    echo "# $1"
    echo "################################################################################"
}

run_quick() {
    banner "TIER 1 (QUICK): qnx-selftest.sh --runtime + vfp-runtime.sh"
    QNX_VARIANT=latest bash "$ROOT/host-scripts/qnx-selftest.sh" --runtime
    QNX_VARIANT=8.5    bash "$ROOT/host-scripts/qnx-selftest.sh" --runtime
    bash "$ROOT/tests/vfp-runtime.sh" 15
    bash "$ROOT/tests/vfp-runtime.sh" 8.5
}

run_full() {
    run_quick
    banner "TIER 2 (FULL): platform-audit.sh + emulator-audit.sh + go-stdlib-test.sh"
    bash "$ROOT/tests/platform-audit.sh" latest
    bash "$ROOT/tests/platform-audit.sh" 8.5
    bash "$ROOT/tests/emulator-audit.sh" latest
    bash "$ROOT/tests/emulator-audit.sh" 8.5
    bash "$ROOT/tests/go-stdlib-test.sh" latest
}

run_heavy() {
    run_full
    banner "TIER 3 (HEAVY): neon-torture + c-torture + runtime + libstdcxx + asm-ab"
    bash "$ROOT/tests/neon-torture.sh" 15
    bash "$ROOT/tests/neon-torture.sh" 8.5
    bash "$ROOT/tests/c-torture.sh" 8.5 15
    bash "$ROOT/tests/runtime.sh" 15
    bash "$ROOT/tests/runtime.sh" 8.5
    bash "$ROOT/tests/libstdcxx.sh" 8.5 15
    QNX_VARIANT=15 bash "$ROOT/tests/asm-ab.sh"
}

case "$MODE" in
    quick) run_quick ;;
    full)  run_full ;;
    heavy) run_heavy ;;
    *) echo "usage: $0 [quick|full|heavy]" >&2; exit 2 ;;
esac
echo
echo "=== ALL $MODE SUITES PASSED ($QNX_IMAGE) ==="
