#!/bin/bash
# Build GCC 15.3.0 (C23 / C++23 / LTO) cross-compiler for QNX 6.5 armle-v7
# from vanilla upstream source + ./port against binutils 2.47 and QNX 6.5 SDP.
#
#   build.sh <gcc-15.3.0.tar.xz> <install-prefix>
set -euxo pipefail

TGT=arm-unknown-nto-qnx6.5.0eabi
SRC_TAR=${1:?usage: build.sh <gcc-15.3.0.tar.xz> <prefix>}
PREFIX=${2:?missing install prefix}
PORT="$(cd "$(dirname "$0")/port" && pwd)"
: "${QNX_TARGET:?QNX_TARGET must be set}" "${QNX_HOST:?QNX_HOST must be set}"

WORK=/tmp/gccbuild
rm -rf "$WORK"; mkdir -p "$WORK/obj"
tar -C "$WORK" -xf "$SRC_TAR"
SRC=$(ls -d "$WORK"/gcc-15.*)

bash "$PORT/apply.sh" "$SRC"

cd "$WORK/obj"
QNX_DINKUM_GATES='-D_HAS_C9X=1 -D_NO_CPP_INLINES=1 -D_HAS_GENERIC_TEMPLATES=0'
export CFLAGS_FOR_TARGET="-g -O2 $QNX_DINKUM_GATES"
export CXXFLAGS_FOR_TARGET="-g -O2 $QNX_DINKUM_GATES"
export LDFLAGS_FOR_TARGET='-Wl,-Bsymbolic'

"$SRC"/configure \
  --target=$TGT --prefix="$PREFIX" --with-sysroot="$QNX_TARGET" \
  --with-gnu-as --with-gnu-ld \
  --with-arch=armv7-a --with-fpu=vfpv3-d16 --with-float=softfp \
  --enable-languages=c,c++ --enable-lto \
  --enable-threads=posix --disable-tls --disable-libssp \
  --enable-__cxa_atexit --enable-shared --enable-static --disable-multilib \
  --disable-nls --disable-libstdcxx-pch \
  --disable-werror

J=$(nproc)
make -j"$J" all-gcc

# C++ math classification + pthread narrowing adapters + wchar_t/size_t fixups.
cp "$PORT/qnx-math.h" "$WORK/obj/gcc/include-fixed/math.h"
cp "$PORT/qnx-pthread.h" "$WORK/obj/gcc/include-fixed/pthread.h"

F="$WORK/obj/gcc/include-fixed/stdlib.h"
if [ -f "$F" ] && ! grep -q wchar-fix "$F"; then
  sed -i 's|#if defined(__WCHAR_T)|#undef _GCC_WCHAR_T /* wchar-fix: <malloc.h> pre-set the guard w/o the typedef; force it */\n#if defined(__WCHAR_T)|' "$F"
fi

rm -f "$WORK/obj/gcc/include-fixed/unistd.h" \
      "$WORK/obj/gcc/include-fixed/sys/types.h"

make -j"$J" all-target-libgcc
make -j"$J" all-target-libstdc++-v3

# Keep RTTI bound locally for QNX EHABI while allowing public non-RTTI data
# (e.g. __once_functor, iostream/locale state) to interpose cleanly.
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

# Assemble static libstdc++.a if libtool built shared-only.
AR="$QNX_HOST/usr/bin/$TGT-ar"; RANLIB="$QNX_HOST/usr/bin/$TGT-ranlib"
DEST="$PREFIX/$TGT/lib/libstdc++.a"
if [ ! -f "$DEST" ]; then
  conv=$(find "$LV" -name 'lib*convenience.a' 2>/dev/null)
  if [ -n "$conv" ]; then
    tmp="$WORK/lsa"; rm -rf "$tmp"; i=0
    for a in $conv; do d="$tmp/$i"; mkdir -p "$d"; ( cd "$d" && "$AR" x "$a" ); i=$((i+1)); done
    compat=$(find "$LV/src/.libs" -maxdepth 1 -name '*.o' 2>/dev/null)
    "$AR" qcs "$DEST" $(find "$tmp" -name '*.o') $compat
    "$RANLIB" "$DEST"
    echo ">> created $DEST ($("$AR" t "$DEST" | wc -l) objects)"
  fi
fi

# Verify neither static nor shared libstdc++ defines recursive math stubs.
if [ -f "$DEST" ]; then
  for member in math_stubs_float.o math_stubs_long_double.o; do
    while "$AR" t "$DEST" | grep -qx "$member"; do
      "$AR" d "$DEST" "$member"
    done
  done
  "$RANLIB" "$DEST"
  if "$QNX_HOST/usr/bin/$TGT-nm" -A --defined-only "$DEST" 2>/dev/null \
       | grep -Eq ' [TW] (ceilf|expf|floorf|powf|sqrtf)$'; then
    echo ">> ERROR: libstdc++.a defines QNX libm float functions" >&2
    exit 1
  fi
fi

for SO in $(find "$PREFIX" -name "libstdc++.so.6*" -type f 2>/dev/null); do
  if "$QNX_HOST/usr/bin/$TGT-nm" -D --defined-only "$SO" 2>/dev/null \
       | grep -Eq " [TW] (powf|sqrtf|fabsf|ceilf|floorf|acosf|tanf|fmodf|hypotf)$"; then
    echo ">> ERROR: $SO defines QNX libm float functions (math stubs built)" >&2
    exit 1
  fi
  if "$QNX_HOST/usr/bin/$TGT-objdump" -d "$SO" 2>/dev/null | grep -q "eafffffe"; then
    echo ">> ERROR: $SO contains self-branching stubs (b .)" >&2
    exit 1
  fi
done

TB="$PREFIX/$TGT/bin"; mkdir -p "$TB"
for t in as ld ar nm ranlib strip objcopy objdump readelf; do
  ln -sf "$QNX_HOST/usr/bin/$TGT-$t" "$TB/$t"
done

find "$PREFIX" -type f -exec sh -c \
  'file "$1" | grep -q "ELF 64-bit.*x86-64" && strip "$1" 2>/dev/null || true' _ {} \;

echo ">> gcc 15.3.0 installed to $PREFIX"
