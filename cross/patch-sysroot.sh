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

# 5. Fix GCC 15 ARMv7 NEON arm_neon.h regression for the 10 float32 intrinsics
#    that lack #ifdef __FAST_MATH__ guards (vcge/vcle/vcgt/vclt/vneg _f32 & q_f32):
#    without -ffast-math, GCC 15 scalarizes vcge/vcle/vcgt/vclt into ~32 VFP
#    instructions + stack spills and lowers vneg to vmov.i32 #0x80000000 + veor.
#    Under #ifndef __FAST_MATH__, emit the exact single hardware NEON instruction
#    (vcge.f32 / vcgt.f32 / vneg.f32); keep GCC's vector operators under __FAST_MATH__.
GCC_MAJOR=$("$P-gcc" -dumpversion | cut -d. -f1)
NEON_H=$("$P-gcc" -print-file-name=include/arm_neon.h)
if [ "$GCC_MAJOR" -ge 15 ] && [ -f "$NEON_H" ] && ! grep -q 'QNX65_NEON_F32_FIX' "$NEON_H"; then
    perl -0777 -pi -e '
        my $s = $_;
        my $n = 0;
        my @cmp_specs = (
            ["vcge_f32",  "float32x2_t", "uint32x2_t", ">=", "vcge.f32 %P0, %P1, %P2"],
            ["vcgeq_f32", "float32x4_t", "uint32x4_t", ">=", "vcge.f32 %q0, %q1, %q2"],
            ["vcle_f32",  "float32x2_t", "uint32x2_t", "<=", "vcge.f32 %P0, %P2, %P1"],
            ["vcleq_f32", "float32x4_t", "uint32x4_t", "<=", "vcge.f32 %q0, %q2, %q1"],
            ["vcgt_f32",  "float32x2_t", "uint32x2_t", ">",  "vcgt.f32 %P0, %P1, %P2"],
            ["vcgtq_f32", "float32x4_t", "uint32x4_t", ">",  "vcgt.f32 %q0, %q1, %q2"],
            ["vclt_f32",  "float32x2_t", "uint32x2_t", "<",  "vcgt.f32 %P0, %P2, %P1"],
            ["vcltq_f32", "float32x4_t", "uint32x4_t", "<",  "vcgt.f32 %q0, %q2, %q1"],
        );
        for my $sp (@cmp_specs) {
            my ($fn, $ft, $rt, $op, $insn) = @$sp;
            my $qop = quotemeta($op);
            my $re = qr/\Q$fn\E \(\Q$ft\E __a, \Q$ft\E __b\)\n\{\n  return \(\Q$rt\E\) \(__a $qop __b\);\n\}/;
            my $rep = "$fn ($ft __a, $ft __b)\n{\n#ifdef __FAST_MATH__\n  return ($rt) (__a $op __b);\n#else\n  /* QNX65_NEON_F32_FIX */\n  $rt __r;\n  __asm__ (\"$insn\" : \"=w\" (__r) : \"w\" (__a), \"w\" (__b));\n  return __r;\n#endif\n}";
            $n += ($s =~ s/$re/$rep/);
        }
        my @neg_specs = (
            ["vneg_f32",  "float32x2_t", "vneg.f32 %P0, %P1"],
            ["vnegq_f32", "float32x4_t", "vneg.f32 %q0, %q1"],
        );
        for my $sp (@neg_specs) {
            my ($fn, $ft, $insn) = @$sp;
            my $re = qr/\Q$fn\E \(\Q$ft\E __a\)\n\{\n  return -__a;\n\}/;
            my $rep = "$fn ($ft __a)\n{\n#ifdef __FAST_MATH__\n  return -__a;\n#else\n  /* QNX65_NEON_F32_FIX */\n  $ft __r;\n  __asm__ (\"$insn\" : \"=w\" (__r) : \"w\" (__a));\n  return __r;\n#endif\n}";
            $n += ($s =~ s/$re/$rep/);
        }
        die "expected 10 arm_neon.h f32 patches, applied $n\n" unless $n == 10;
        $_ = $s;
    ' "$NEON_H"
fi
