#!/bin/bash
# Build the GCC 8.5.0 arm-unknown-nto-qnx6.5.0eabi cross-compiler (C++17) from
# vanilla upstream source + the port in ./port, against the QNX 6.5 sysroot.
# Forward-port of gcc/build.sh (GCC 4.9.4). Installs to $PREFIX. Runs inside
# the gcc-build Docker stage (QNX SDP + host build tools present,
# QNX_HOST/QNX_TARGET set).
#
#   build.sh <gcc-8.5.0.tar.xz> <install-prefix>
set -euxo pipefail

TGT=arm-unknown-nto-qnx6.5.0eabi
SRC_TAR=${1:?usage: build.sh <gcc-8.5.0.tar.xz> <prefix>}
PREFIX=${2:?missing install prefix}
PORT="$(cd "$(dirname "$0")/port" && pwd)"
: "${QNX_TARGET:?QNX_TARGET must be set}" "${QNX_HOST:?QNX_HOST must be set}"

WORK=/tmp/gccbuild
rm -rf "$WORK"; mkdir -p "$WORK/obj"
tar -C "$WORK" -xf "$SRC_TAR"
SRC=$(ls -d "$WORK"/gcc-8.*)

# apply the arm-nto-qnx port (config.gcc stanza, arm/nto.h, sync.md dmb, ...)
bash "$PORT/apply.sh" "$SRC"

cd "$WORK/obj"
# Host compiler compatibility for Debian Trixie (GCC 14): GCC 8.5 predates
# GCC 11's default C++17 and GCC 14's promoted C pointer/implicit errors.
export CFLAGS="-O2 -Wno-error=incompatible-pointer-types -Wno-error=implicit-function-declaration -Wno-error=int-conversion"
export CXXFLAGS="-O2 -std=gnu++11"

# Match the compiler's Dinkum gates in configure probes and target builds.
# GNU cmath owns classification and arithmetic overloads; raw QNX templates
# would otherwise make the obsolete-isinf/isnan probes lie about libc symbols.
# The -g -O2 defaults must be repeated: setting *FLAGS_FOR_TARGET replaces them.
QNX_DINKUM_GATES='-D_HAS_C9X=1 -D_NO_CPP_INLINES=1 -D_HAS_GENERIC_TEMPLATES=0'
export CFLAGS_FOR_TARGET="-g -O2 $QNX_DINKUM_GATES"
export CXXFLAGS_FOR_TARGET="-g -O2 $QNX_DINKUM_GATES"

# -Bsymbolic for the target shared libs (i.e. libstdc++.so - libgcc is
# static-only here): under --target2=rel, .ARM.extab references to the
# library's own EXPORTED typeinfos are preemptible and ld emits R_ARM_REL32
# dynamic relocations - a type QNX 6.5's ldqnx.so.2 does not know ("unknown
# relocation type", library refuses to load). -Bsymbolic binds them locally
# so they resolve at link time (QEMU-verified: the REL32s disappear). The
# stock 4.4 libstdc++.so.6.0.13 shipped with zero dynamic relocs in extab -
# same convention. Exported non-RTTI data is exempted in a second link below:
# otherwise COPY relocations split cout/call_once state between executable/DSO.
# A global new/delete replacement still does not interpose inside this DSO;
# use -static-libstdc++ if you need that.
export LDFLAGS_FOR_TARGET='-Wl,-Bsymbolic'

# configure probes the modern binutils (2.47) already installed in $QNX_HOST,
# enabling LTO plugins, native UAL/CFI, and DWARF 4+.
"$SRC"/configure \
  --target=$TGT --prefix="$PREFIX" --with-sysroot="$QNX_TARGET" \
  --with-gnu-as --with-gnu-ld \
  --with-arch=armv7-a --with-fpu=vfpv3-d16 --with-float=softfp \
  --enable-languages=c,c++ --enable-lto \
  --enable-threads=posix --disable-tls --disable-libssp \
  --enable-__cxa_atexit --enable-shared --enable-static --disable-multilib \
  --disable-nls --disable-libstdcxx-pch \
  --enable-libstdcxx-filesystem-ts \
  --disable-werror

J=$(nproc)
make -j"$J" all-gcc

# Configure must see working C++ classification macros even before GNU cmath
# is installed. Keep this adapter in the compiler include-fixed directory so
# stock QNX/GCC 4.9 and C translation units retain their existing headers.
cp "$PORT/qnx-math.h" "$WORK/obj/gcc/include-fixed/math.h"

# wchar_t fix: fixincludes regenerates include-fixed/stdlib.h from the QNX
# sysroot on every all-gcc; <malloc.h> pre-sets _GCC_WCHAR_T without the typedef
# so bare <stdlib.h> drops wchar_t in C - force the undef. (Idempotent; guarded,
# so if 8.5's fixincludes no longer rewrites it this is a no-op.)
F="$WORK/obj/gcc/include-fixed/stdlib.h"
if [ -f "$F" ] && ! grep -q wchar-fix "$F"; then
  sed -i 's|#if defined(__WCHAR_T)|#undef _GCC_WCHAR_T /* wchar-fix: <malloc.h> pre-set the guard w/o the typedef; force it */\n#if defined(__WCHAR_T)|' "$F"
fi

# size_t fix: fixincludes' "gnu_types" fix rewrites QNX's size_t typedef in
# unistd.h/sys/types.h under the _GCC_SIZE_T guard (GCC's own <stddef.h> guard),
# leaving size_t undefined when those are included without <stddef.h> first.
# The SDP originals are correct and that rewrite is fixincludes' ONLY change to
# these two headers, so drop the broken copies. (See gcc/build.sh for the full
# story.)
rm -f "$WORK/obj/gcc/include-fixed/unistd.h" \
      "$WORK/obj/gcc/include-fixed/sys/types.h"

make -j"$J" all-target-libgcc
make -j"$J" all-target-libstdc++-v3

# Keep RTTI bound locally for QNX EHABI, but allow public data to interpose.
# With blanket -Bsymbolic, e.g. __once_functor is written via an executable
# COPY relocation while __once_proxy reads the DSO private copy and throws
# bad_function_call. Derive the list from the actual exports rather than a
# hand-maintained subset (iostream/locale/allocator state needs this too).
LV="$WORK/obj/$TGT/libstdc++-v3"
DYNAMIC_LIST="$WORK/libstdcxx-data.list"
{
  echo '{'
  "$QNX_HOST/usr/bin/$TGT-nm" -D --defined-only "$LV/src/.libs/libstdc++.so" \
    | awk '$2 ~ /^[BDGRSV]$/ && $3 !~ /^_ZT/ { sub(/@.*/, "", $3); print "  " $3 ";" }'
  echo '};'
} > "$DYNAMIC_LIST"
grep -q '__once_functor;' "$DYNAMIC_LIST"
rm -f "$LV/src/libstdc++.la"
make -C "$LV/src" -j"$J" \
  "LDFLAGS=$LDFLAGS_FOR_TARGET -Wl,--dynamic-list=$DYNAMIC_LIST"
make install-gcc install-target-libgcc install-target-libstdc++-v3

# Static libstdc++.a: same story as 4.9 - the shared-enabled libtool build
# produces only libstdc++.so (old_library=''), so assemble the .a from the
# convenience archives if make didn't install one. PIC objects archive fine.
AR="$QNX_HOST/usr/bin/$TGT-ar"; RANLIB="$QNX_HOST/usr/bin/$TGT-ranlib"
DEST="$PREFIX/$TGT/lib/libstdc++.a"
LV="$WORK/obj/$TGT/libstdc++-v3"
echo ">> libstdc++-v3 static state:"
grep -E '^build_old_libs=' "$LV/libtool" 2>/dev/null | sed 's/^/     /' || true
grep -E '^old_library=' "$LV/src/libstdc++.la" 2>/dev/null | sed 's/^/     /' || true
if [ ! -f "$DEST" ]; then
  conv=$(find "$LV" -name 'lib*convenience.a' 2>/dev/null)
  if [ -n "$conv" ]; then
    echo ">> assembling static libstdc++.a from convenience archives + src compat objects:"
    echo "$conv" | sed 's/^/     /'
    tmp="$WORK/lsa"; rm -rf "$tmp"; i=0
    for a in $conv; do d="$tmp/$i"; mkdir -p "$d"; ( cd "$d" && "$AR" x "$a" ); i=$((i+1)); done
    compat=$(find "$LV/src/.libs" -maxdepth 1 -name '*.o' 2>/dev/null)
    "$AR" qcs "$DEST" $(find "$tmp" -name '*.o') $compat
    "$RANLIB" "$DEST"
    echo ">> created $DEST ($("$AR" t "$DEST" | wc -l) objects)"
  else
    echo ">> WARNING: no libstdc++ convenience archives found - libstdc++.a not built" >&2
  fi
fi

# QNX's Dinkum <math.h> already supplies the float/long-double entry points
# from libm.  libstdc++'s compatibility math_stubs objects are not valid on
# this target: their powf/sqrtf/etc. wrappers resolve back to themselves and
# recurse forever.  They can appear twice because the fallback archive above
# combines convenience archives with src/.libs compatibility objects, and the
# SDP ar removes only one same-named member per invocation.  Remove every copy
# so static-libstdc++ users resolve these functions from the real libm.so.2.
if [ -f "$DEST" ]; then
  for member in math_stubs_float.o math_stubs_long_double.o; do
    while "$AR" t "$DEST" | grep -qx "$member"; do
      "$AR" d "$DEST" "$member"
    done
  done
  "$RANLIB" "$DEST"
  if "$AR" t "$DEST" | grep -Eq '^math_stubs_(float|long_double)\.o$'; then
    echo ">> ERROR: invalid libstdc++ math stubs remain in $DEST" >&2
    exit 1
  fi
  if "$QNX_HOST/usr/bin/$TGT-nm" -A --defined-only "$DEST" 2>/dev/null \
       | grep -Eq ' [TW] (ceilf|expf|floorf|powf|sqrtf)$'; then
    echo ">> ERROR: libstdc++.a still defines QNX libm float functions" >&2
    exit 1
  fi
  echo ">> static libstdc++.a math stubs removed; float math resolves to libm"
fi

# The stubs should not exist at all now that crossconfig declares the real libm
# functions (gcc/port/apply.sh). Guard the SHARED library too: that is the path
# the test suite never exercised - libstdcxx.sh is -fsyntax-only, the runtime
# suite is pure C, and the self-test only inspects libstdc++.a - which is how
# 15 self-branching stubs shipped inside libstdc++.so.6 unnoticed.
for SO in $(find "$PREFIX" -name "libstdc++.so.6*" -type f 2>/dev/null); do
  if "$QNX_HOST/usr/bin/$TGT-nm" -D --defined-only "$SO" 2>/dev/null \
       | grep -Eq " [TW] (powf|sqrtf|fabsf|ceilf|floorf|acosf|tanf|fmodf|hypotf)$"; then
    echo ">> ERROR: $SO still defines QNX libm float functions (math stubs built)" >&2
    exit 1
  fi
  if "$QNX_HOST/usr/bin/$TGT-objdump" -d "$SO" 2>/dev/null | grep -q "eafffffe"; then
    echo ">> ERROR: $SO contains self-branching stubs (b .)" >&2
    exit 1
  fi
done
echo ">> shared libstdc++.so carries no math stubs either"

# C++17 <filesystem> lives in libstdc++fs.a in GCC 8 (moved into libstdc++.so
# only in GCC 9) - users link -lstdc++fs. Verify it was installed.
if ls "$PREFIX/$TGT/lib"/libstdc++fs.a >/dev/null 2>&1; then
  echo ">> libstdc++fs.a present ($(du -h "$PREFIX/$TGT/lib"/libstdc++fs.a | cut -f1))"
else
  echo ">> WARNING: libstdc++fs.a missing - std::filesystem won't link" >&2
fi

# reuse QNX's binutils: expose them where the installed gcc looks for as/ld
# ($prefix/$target/bin), so the toolchain works with no -B/PATH gymnastics.
TB="$PREFIX/$TGT/bin"; mkdir -p "$TB"
for t in as ld ar nm ranlib strip objcopy objdump readelf; do
  ln -sf "$QNX_HOST/usr/bin/$TGT-$t" "$TB/$t"
done

# strip the x86-64 host binaries (cc1/cc1plus/lto1/drivers)
find "$PREFIX" -type f -exec sh -c \
  'file "$1" | grep -q "ELF 64-bit.*x86-64" && strip "$1" 2>/dev/null || true' _ {} \;

echo ">> gcc 8.5.0 installed to $PREFIX"
