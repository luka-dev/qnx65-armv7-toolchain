#!/bin/bash
# Apply the arm-*-nto-qnx* target port onto a vanilla GCC 15.3 tree.
# Targets QNX 6.5.0 armle-v7 sysroot + GNU binutils 2.47. Idempotent.
set -eu
SRC=$(cd "$(dirname "$0")" && pwd)
GCCDIR=${1:-$PWD}
cd "$GCCDIR"
[ -f gcc/config.gcc ] || { echo "not a gcc source tree: $GCCDIR" >&2; exit 1; }

echo ">> dropping arm/nto.h + arm/nto.opt + arm/nto.opt.urls"
cmp -s "$SRC/arm-nto.h"        gcc/config/arm/nto.h        || cp "$SRC/arm-nto.h"        gcc/config/arm/nto.h
cmp -s "$SRC/arm-nto.opt"      gcc/config/arm/nto.opt      || cp "$SRC/arm-nto.opt"      gcc/config/arm/nto.opt
cmp -s "$SRC/arm-nto.opt.urls" gcc/config/arm/nto.opt.urls || cp "$SRC/arm-nto.opt.urls" gcc/config/arm/nto.opt.urls

if grep -q 'arm\*-\*-nto-qnx\*' gcc/config.gcc; then
  echo ">> config.gcc already patched, skipping"
else
  echo ">> inserting arm nto stanza into gcc/config.gcc (no dbxelf.h in GCC 14+)"
  awk '
    /^arm\*-\*-eabi\* \| arm\*-\*-symbianelf\* \| arm\*-\*-rtems\* \| arm\*-\*-fuchsia\*\)/ && !done {
      print "arm*-*-nto-qnx*)\t\t\t# QNX Neutrino ARM EABI (armle-v7, softfp)"
      print "\tdefault_use_cxa_atexit=yes"
      print "\ttm_file=\"elfos.h arm/unknown-elf.h arm/elf.h arm/bpabi.h arm/aout.h arm/arm.h arm/nto.h\""
      print "\ttmake_file=\"${tmake_file} arm/t-arm arm/t-arm-elf arm/t-bpabi\""
      print "\ttarget_cpu_cname=\"generic-armv7-a\""
      print "\textra_options=\"${extra_options} arm/nto.opt\""
      print "\tgnu_ld=yes"
      print "\tgas=yes"
      print "\t;;"
      done=1
    }
    { print }
  ' gcc/config.gcc > gcc/config.gcc.new && mv gcc/config.gcc.new gcc/config.gcc
fi

if grep -q 'arm\*-\*-nto-qnx\*' libgcc/config.host; then
  echo ">> libgcc/config.host already patched, skipping"
else
  echo ">> inserting arm nto entry into libgcc/config.host"
  awk '
    /^arm\*-\*-eabi\* \| arm\*-\*-symbianelf\* \| arm\*-\*-rtems\*\)/ && !done {
      print "arm*-*-nto-qnx*)\t\t\t# mirror of arm eabi recipe"
      print "\ttmake_file=\"${tmake_file} arm/t-arm arm/t-elf t-fixedpoint-gnu-prefix\""
      print "\ttm_file=\"$tm_file arm/bpabi-lib.h\""
      print "\ttmake_file=\"${tmake_file} arm/t-bpabi\""
      print "\textra_parts=\"crtbegin.o crtbeginS.o crtbeginT.o crtend.o crtendS.o crti.o crtn.o\""
      print "\ttmake_file=\"$tmake_file t-softfp-sfdf t-softfp-excl arm/t-softfp t-softfp t-libgcc-pic t-crtstuff-pic\""
      print "\tunwind_header=config/arm/unwind-arm.h"
      print "\t;;"
      done=1
    }
    { print }
  ' libgcc/config.host > libgcc/config.host.new && mv libgcc/config.host.new libgcc/config.host
fi

echo ">> libgcov.h: include <stdint.h> for intptr_t (QNX headers don't pull it transitively)"
if [ -f libgcc/libgcov.h ] && ! grep -q '#include <stdint.h>' libgcc/libgcov.h; then
  sed -i 's|#include "gcov-io.h"|#include <stdint.h>\n#include "gcov-io.h"|' libgcc/libgcov.h
fi

echo ">> widening libstdc++ qnx os match (qnx6.[12]* -> qnx*; GCC 15 config.sub canonicalizes nto-qnx6.5.0eabi -> nto-qnx)"
sed -i 's/qnx6\.\[12\]\*)/qnx*)/' libstdc++-v3/configure.host

CA=libstdc++-v3/src/c++11/compatibility-atomic-c++0x.cc
if [ -f "$CA" ] && ! grep -q '#include <cstddef>' "$CA"; then
  sed -i 's|#include "gstdint.h"|#include <cstddef>\n#include "gstdint.h"|' "$CA"
fi

# Note: GCC 15 upstream already uses `struct std::_Sqrt` etc. in valarray_after.h,
# so the GCC 8.5 valarray sed is unnecessary here.

echo ">> system_error.cc: skip EALREADY case when it aliases EBUSY (QNX 6.5 quirk)"
sed -i 's/^#ifdef EALREADY$/#if defined(EALREADY) \&\& (!defined(EBUSY) || EALREADY != EBUSY)/' \
    libstdc++-v3/src/c++11/system_error.cc

echo ">> installing QNX os_defines.h and ctype_base.h"
for D in config/os/generic config/os/qnx/qnx6.1; do
  cmp -s "$SRC/qnx-os_defines.h" "libstdc++-v3/$D/os_defines.h" \
    || cp "$SRC/qnx-os_defines.h" "libstdc++-v3/$D/os_defines.h"
done
cmp -s "$SRC/qnx-ctype_base.h" libstdc++-v3/config/os/qnx/qnx6.1/ctype_base.h \
  || cp "$SRC/qnx-ctype_base.h" libstdc++-v3/config/os/qnx/qnx6.1/ctype_base.h

if ! grep -q 'QNX suffixed libm macros' libstdc++-v3/include/c_global/cmath; then
  sed -i '/^#undef tanh$/a\
// QNX suffixed libm macros\
#undef cosf\
#undef coshf\
#undef sinf\
#undef sinhf\
#undef logf\
#undef log10f\
#undef log2f\
#undef cosl\
#undef coshl\
#undef sinl\
#undef sinhl\
#undef logl\
#undef log10l\
#undef log2l' libstdc++-v3/include/c_global/cmath
fi

echo ">> widening libstdc++ crossconfig qnx target case (6.1/6.2 -> *-qnx*)"
sed -i 's/\*-qnx6\.1\* | \*-qnx6\.2\*)/*-qnx*)/' \
    libstdc++-v3/crossconfig.m4 libstdc++-v3/configure

echo ">> declaring QNX clocks + all 23 float & 23 long-double libm functions"
QNX_MATH_FNS="acos asin atan atan2 ceil exp fabs floor fmod frexp hypot ldexp modf pow sqrt tan tanh"

qnx_math_insert() {
    awk -v fns="$QNX_MATH_FNS" -v mode="$2" '
        /\*-qnx\*/ && /\)/ && !done { inqnx = 1 }
        { print }
        inqnx && /HAVE_SINHL/ {
            nc = split("_GLIBCXX_USE_CLOCK_MONOTONIC _GLIBCXX_USE_CLOCK_REALTIME _GLIBCXX_USE_NANOSLEEP _GLIBCXX_USE_SCHED_YIELD", clocks, " ")
            for (c = 1; c <= nc; c++) {
                if (mode == "m4")
                    printf "    AC_DEFINE(%s)\n", clocks[c]
                else
                    printf "    $as_echo \"#define %s 1\" >>confdefs.h\n\n", clocks[c]
            }
            n = split(fns, a, " ")
            for (i = 1; i <= n; i++) {
                u = toupper(a[i])
                if (mode == "m4") {
                    printf "    AC_DEFINE(HAVE_%sF)\n", u
                    printf "    AC_DEFINE(HAVE_%sL)\n", u
                } else {
                    printf "    $as_echo \"#define HAVE_%sF 1\" >>confdefs.h\n\n", u
                    printf "    $as_echo \"#define HAVE_%sL 1\" >>confdefs.h\n\n", u
                }
            }
            inqnx = 0
            done = 1
        }
        END { if (!done) exit 1 }
    ' "$1" > "$1.qnxmath" && mv "$1.qnxmath" "$1"
}

qnx_math_insert libstdc++-v3/crossconfig.m4 m4
qnx_math_insert libstdc++-v3/configure     sh

for macro in HAVE_POWF HAVE_SQRTF HAVE_FABSF HAVE_POWL HAVE_SQRTL _GLIBCXX_USE_CLOCK_MONOTONIC; do
    grep -q "$macro" libstdc++-v3/crossconfig.m4 \
      || { echo ">> ERROR: $macro not added to crossconfig.m4" >&2; exit 1; }
    grep -q "$macro" libstdc++-v3/configure \
      || { echo ">> ERROR: $macro not added to configure" >&2; exit 1; }
done

echo ">> done. arm*-*-nto-qnx* port applied (gcc 15.3)."
