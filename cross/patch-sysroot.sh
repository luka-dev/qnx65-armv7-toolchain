#!/bin/sh
# Post-install QNX 6.5 sysroot hygiene fixes & SSP runtime archive.
# Idempotent, ABI-neutral on armle-v7.
set -eu

H="${QNX_TARGET:?QNX_TARGET not set}/usr/include"
L="$QNX_TARGET/armle-v7/usr/lib"

# 1. Strip redundant __attribute__((__aligned__(N))) from fixed-width int typedefs
#    in sys/compiler_gnu.h (PR #1). On armle-v7 (AAPCS), natural alignment is
#    already 1/2/4/8 bytes, and leaving __aligned__ on typedefs triggers
#    -Wignored-attributes (-Werror failure) on every STL class template taking
#    int8_t..uint64_t, time_t, off_t, etc.
sed -E -i 's/ *__attribute__\(\(__aligned__\([0-9]+\)\)\)//g' "$H/sys/compiler_gnu.h"

# 2. Guard raw `typedef __WCHAR_T wchar_t;` in C headers against C++ where
#    wchar_t is a built-in keyword (PR #1).
for f in "$H/wchar.h" "$H/stddef.h" "$H/stdlib.h" "$H/curses.h"; do
    [ -f "$f" ] || continue
    sed -i 's/^#if defined(__WCHAR_T)$/#if defined(__WCHAR_T) \&\& !defined(__cplusplus)/' "$f"
done

# 3. Build libssp.a AND fold qnx_ssp.o into libgcc.a so -fstack-protector* links
#    automatically even when Makefiles put -fstack-protector-strong only in CFLAGS
#    (archive members are pulled on demand -> 0 bytes added when unused).
P=arm-unknown-nto-qnx6.5.0eabi
"$P-gcc" -O2 -fPIC -fno-stack-protector -c /opt/qnx-cross/qnx_ssp.c -o /tmp/qnx_ssp.o
"$P-ar" rcs "$L/libssp.a" /tmp/qnx_ssp.o
"$P-ar" rcs "$("$P-gcc" -print-libgcc-file-name)" /tmp/qnx_ssp.o
ln -sf libssp.a "$L/libssp_nonshared.a"
rm -f /tmp/qnx_ssp.o

# 4. Autoload GCC's liblto_plugin.so in binutils' bfd-plugins dirs so plain
#    `ar`, `ranlib`, and `nm` (used by FFmpeg, RetroArch, PPSSPP, CMake/Autotools)
#    handle -flto static archives transparently without needing gcc-ar.
LTO_PLUG=$(ls "$QNX_HOST/usr/libexec/gcc/$P"/*/liblto_plugin.so 2>/dev/null | head -1 || true)
if [ -n "$LTO_PLUG" ] && [ -f "$LTO_PLUG" ]; then
    mkdir -p "$QNX_HOST/usr/lib/bfd-plugins" "$QNX_HOST/usr/$P/lib/bfd-plugins"
    ln -sf "$LTO_PLUG" "$QNX_HOST/usr/lib/bfd-plugins/liblto_plugin.so"
    ln -sf "$LTO_PLUG" "$QNX_HOST/usr/$P/lib/bfd-plugins/liblto_plugin.so"
fi
