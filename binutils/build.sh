#!/bin/bash
# Build full GNU binutils (gas, ld, ar, ranlib, nm, objcopy, objdump, readelf,
# strip, addr2line, c++filt, size, strings) for arm-unknown-nto-qnx6.5.0eabi.
#
# WHY full binutils 2.47:
#   1. The SDP ships gas 2.19.1 (2007), which mis-encodes three of the four VFP
#      multiply-accumulate mnemonics (vmls/vnmla/vnmls) with flipped signs.
#   2. Modern ld 2.47 (with --enable-plugins) enables native 64-bit linking,
#      LTO (-flto), modern ARM EABI attributes (no more "Unknown EABI object
#      attribute 34"), and readiness for GCC 15.3.
#   3. Modern readelf/objdump/addr2line understand DWARF 4/5 out of the box.
#
# QNX 6.5 ldqnx.so.2 compatibility:
#   - Patch ld/emulparams/armnto.sh to keep 4 KB page alignment (MAXPAGESIZE=0x1000)
#     matching the stock 2.19 armnto script.
#   - Disable RELRO and separate-code defaults so executables/DSOs keep the
#     classic 2-PT_LOAD (RX + RW) layout that QNX 6.5 ldqnx.so.2 and mkifs expect.
#   - The stock 2.19 as/ld stay preserved alongside as ...-as-2.19 / ...-ld-2.19
#     in the image for A/B comparison.
#
#   build.sh <binutils-x.y.tar.xz> <install-prefix>
set -euxo pipefail

TGT=arm-unknown-nto-qnx6.5.0eabi
SRC_TAR=${1:?usage: build.sh <binutils tarball> <prefix>}
PREFIX=${2:?missing install prefix}
: "${QNX_TARGET:?QNX_TARGET must be set}"

# Debian's make/bison/gcc ahead of the SDP's 2010-era host tools.
export PATH=/usr/bin:/bin:$PATH

WORK=/tmp/binutilsbuild
rm -rf "$WORK"; mkdir -p "$WORK/obj"
tar -C "$WORK" -xf "$SRC_TAR"
SRC=$(ls -d "$WORK"/binutils-*)

# Keep QNX 6.5's 4 KB page alignment in the armnto linker script (modern ARM
# BFD defaults MAXPAGESIZE to 64 KB unless pinned), define _btext at the start
# of .text (required when mkifs relinks QNX 6.5 procnto-smp), and merge ARM
# EHABI .ARM.extab/.ARM.exidx with __exidx_start/__exidx_end (upstream armnto.sh
# never got the ARM EABI OTHER_READONLY_SECTIONS stanza that stock ld 2.19 had).
ARMNTO="$SRC/ld/emulparams/armnto.sh"
grep -q '^MAXPAGESIZE=' "$ARMNTO"
sed -i 's/^MAXPAGESIZE=.*/MAXPAGESIZE=0x1000\nCOMMONPAGESIZE=0x1000/' "$ARMNTO"
cat >> "$ARMNTO" <<'EOF'
TEXT_START_SYMBOLS='PROVIDE (_btext = .);'
OTHER_READONLY_SECTIONS="
  .ARM.extab ${RELOCATING-0} : { *(.ARM.extab${RELOCATING+* .gnu.linkonce.armextab.*}) }
  ${RELOCATING+ PROVIDE_HIDDEN (__exidx_start = .); }
  .ARM.exidx ${RELOCATING-0} : { *(.ARM.exidx${RELOCATING+* .gnu.linkonce.armexidx.*}) }
  ${RELOCATING+ PROVIDE_HIDDEN (__exidx_end = .); }"
EOF

cd "$WORK/obj"
"$SRC"/configure \
  --target=$TGT --prefix="$PREFIX" --with-sysroot="$QNX_TARGET" \
  --enable-plugins --enable-relro=no --enable-separate-code=no \
  --enable-default-hash-style=sysv \
  --disable-nls --disable-werror --disable-sim --disable-gdb \
  --disable-gprofng --disable-gold

# MAKEINFO=true: manuals are not wanted.
J=$(nproc)
make -j"$J" MAKEINFO=true all-gas all-binutils all-ld
make MAKEINFO=true install-gas install-binutils install-ld

# Strip x86-64 host binaries to keep the image compact.
find "$PREFIX" -type f -exec sh -c \
  'file "$1" | grep -q "ELF 64-bit.*x86-64" && strip "$1" 2>/dev/null || true' _ {} \;

for tool in as ld ar ranlib nm strip objcopy objdump readelf addr2line c++filt size strings; do
  test -x "$PREFIX/bin/$TGT-$tool"
done
"$PREFIX/bin/$TGT-as" --version | head -1
"$PREFIX/bin/$TGT-ld" --version | head -1
"$PREFIX/bin/$TGT-ld" --verbose | grep -q '_btext'
"$PREFIX/bin/$TGT-ld" --verbose | grep -q '__exidx_start'
