#!/usr/bin/env bash
# Apply the QNX-6.5 std-port deltas:
#   1) Patch a libc crate directory ($HERE/libc-qnx65 by default, or the path
#      passed to `--libc-only <dir>`): drop in arm.rs and apply targeted
#      in-place edits to nto/mod.rs (and nto/arch/mod.rs in libc >= 0.2.191).
#   2) Patch the active nightly toolchain's rustlib std source for QNX 6.5
#      (32-bit time_t, struct stat __old_st_*time, /dev/random WouldBlock retry,
#      _cmdname for current_exe).
#   3) Wire every rustlib library/*/Cargo.toml libc dependency directly to
#      path = "$LIBC_DIR" so `-Z build-std` never needs `--config patch.crates-io`
#      (avoiding [[patch.unused]] pollution in user Cargo.lock and keeping
#      --locked / --frozen / read-only /src mounts working cleanly).
# Idempotent: safe to run repeatedly.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LIBC_ONLY=0
if [ "${1:-}" = "--libc-only" ]; then
  [ -n "${2:-}" ] || { echo "usage: $0 --libc-only <libc-crate-dir>" >&2; exit 2; }
  LIBC_ONLY=1
  LIBC_DIR="$2"
else
  LIBC_DIR="${QNX_LIBC_DIR:-$HERE/libc-qnx65}"
fi

# --- 1) libc: patch the standalone crate (or an unpacked registry libc dir)
[ -d "$LIBC_DIR/src/unix/nto" ] || { echo "libc crate not found at $LIBC_DIR" >&2; exit 1; }

MOD="$LIBC_DIR/src/unix/nto/mod.rs"
ARCH_MOD="$MOD"
ARM_DST="$LIBC_DIR/src/unix/nto/arm.rs"
if [ -f "$LIBC_DIR/src/unix/nto/arch/mod.rs" ]; then
  ARCH_MOD="$LIBC_DIR/src/unix/nto/arch/mod.rs"
  ARM_DST="$LIBC_DIR/src/unix/nto/arch/arm.rs"
fi
cp "$HERE/vendor/libc/src/unix/nto/arm.rs" "$ARM_DST"

# a) Ensure __old_st_{m,a,c}time remain pub (libc 0.2.191+ made them private,
#    but QNX 6.5 struct stat has only these 32-bit timestamp fields).
perl -0pi -e 's/^(\s+)(?:pub\s+)?(__old_st_[mac]time:\s+crate::_Time32t,)/$1pub $2/mg' "$MOD"
# b) Do not link -lregex on nto65 (QNX 6.5 folds regex into libc.a).
perl -0pi -e 's/#\[cfg_attr\(not\(target_env = "nto70"\), link\(name = "regex"\)\)\]/#[cfg_attr(not(any(target_env = "nto70", target_env = "nto65")), link(name = "regex"))]/' "$MOD"
# c) Select io_pkt network stack on nto65 (added in libc 0.2.191+).
perl -0pi -e 's/if #\[cfg\(any\(target_env = "nto70", target_env = "nto71"\)\)\]/if #[cfg(any(target_env = "nto65", target_env = "nto70", target_env = "nto71"))]/' "$MOD"
# d) Wire in target_arch = "arm" module.
if ! grep -q 'target_arch = "arm"' "$ARCH_MOD"; then
  perl -0pi -e 's/(else if #\[cfg\(target_arch = "aarch64"\)\] \{\s*mod aarch64;\s*pub use self::aarch64::\*;\s*\})/$1 else if #[cfg(target_arch = "arm")] {\n        mod arm;\n        pub use self::arm::*;\n    }/s' "$ARCH_MOD"
fi
grep -q 'pub __old_st_mtime:' "$MOD" || { echo "failed to expose __old_st_mtime in $MOD" >&2; exit 1; }
grep -q 'target_env = "nto65"' "$MOD" || { echo "failed to patch nto65 attrs in $MOD" >&2; exit 1; }
grep -q 'target_arch = "arm"' "$ARCH_MOD" || { echo "failed to wire arm module in $ARCH_MOD" >&2; exit 1; }
echo "libc nto fork -> $LIBC_DIR"
[ "$LIBC_ONLY" = 0 ] || exit 0

# --- 2) std source: 32-bit time_t + random + current_exe fixes (idempotent)
STD="$(rustc --print sysroot)/lib/rustlib/src/rust/library/std/src/sys"
[ -d "$STD" ] || { echo "rustlib std src not found at $STD (need rust-src component)" >&2; exit 1; }

# time.rs: TIMESPEC_MAX_CAPPED uses `as i64` -> width-agnostic `as _`
perl -0pi -e 's/(tv_sec: \(u64::MAX \/ NSEC_PER_SEC\) as )i64/$1_/;
              s/(tv_nsec: \(u64::MAX % NSEC_PER_SEC\) as )i64/$1_/' \
  "$STD/pal/unix/time.rs"

# fs/unix.rs: QNX 6.5's struct stat has only 32-bit st_*time (__old_st_*time)
# and no st_*tim timespec fields.
perl -0pi -e 's/self\.stat\.st_mtim\.tv_sec/self.stat.__old_st_mtime as i64/g;
              s/self\.stat\.st_atim\.tv_sec/self.stat.__old_st_atime as i64/g;
              s/self\.stat\.st_ctim\.tv_sec/self.stat.__old_st_ctime as i64/g;
              s/self\.stat\.st_mtim\.tv_nsec/0/g;
              s/self\.stat\.st_atim\.tv_nsec/0/g;
              s/self\.stat\.st_ctim\.tv_nsec/0/g' \
  "$STD/fs/unix.rs"

# random: QNX /dev/random EAGAINs before its pool is primed + no /dev/urandom
cp "$HERE/port/patches/std_random_unix_legacy.rs" "$STD/random/unix_legacy.rs"

# current_exe: QNX 6.5 has no /proc/self/exefile; try libc _cmdname first
# (in-place patch so upstream additions like SplitPathsRef stay intact).
if ! grep -q '_cmdname' "$STD/paths/unix.rs"; then
  perl -0pi -e 's|(let mut e = crate::fs::read\("/proc/self/exefile"\)\?;)|unsafe extern "C" { fn _cmdname(name: *mut crate::ffi::c_char) -> *mut crate::ffi::c_char; }\n    let p = unsafe { _cmdname(crate::ptr::null_mut()) };\n    if !p.is_null() {\n        let bytes = unsafe { crate::ffi::CStr::from_ptr(p) }.to_bytes().to_vec();\n        if !bytes.is_empty() {\n            return Ok(PathBuf::from(OsString::from_vec(bytes)));\n        }\n    }\n    $1|' "$STD/paths/unix.rs"
fi
grep -q '_cmdname' "$STD/paths/unix.rs" || { echo "failed to patch current_exe in $STD/paths/unix.rs" >&2; exit 1; }

echo "std time_t + random + current_exe patches -> $STD"

# --- 3) rustlib library/*/Cargo.toml: wire build-std's libc directly to $LIBC_DIR
LIB_DIR="$(rustc --print sysroot)/lib/rustlib/src/rust/library"
patched_count=0
for toml in "$LIB_DIR"/*/Cargo.toml; do
  if grep -qE '^[[:space:]]*libc[[:space:]]*=[[:space:]]*["{]' "$toml"; then
    LIBC_DIR="$LIBC_DIR" perl -0pi -e '
      my $p = $ENV{LIBC_DIR};
      s/^(\s*libc\s*=\s*)"([^"]+)"/$1\{ version = "$2", path = "$p" \}/mg;
      s/^(\s*libc\s*=\s*\{\s*)(?!.*path\s*=)/$1path = "$p", /mg;
    ' "$toml"
    grep -q "path = \"$LIBC_DIR\"" "$toml" || {
      echo "failed to wire libc path in $toml" >&2
      exit 1
    }
    patched_count=$((patched_count + 1))
  fi
done
[ "$patched_count" -ge 8 ] || {
  echo "expected >= 8 library/*/Cargo.toml libc entries patched, got $patched_count" >&2
  exit 1
}
echo "rustlib build-std libc path ($patched_count crates) -> $LIBC_DIR"
