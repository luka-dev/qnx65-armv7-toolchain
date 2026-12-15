/* Definitions for ARM running QNX Neutrino 6.5 (armle-v7, EABI/softfp).
   Port for GCC 15.3.0 targeting the QNX 6.5 SDP sysroot + GNU binutils 2.47:
     - target triplet arm-unknown-nto-qnx6.5.0eabi
     - dynamic linker /usr/lib/ldqnx.so.2
     - ld emulation 'armnto' (4 KB pages, _btext, .ARM.exidx/.ARM.extab)
     - default -march=armv7-a -mfpu=vfpv3-d16 -mfloat-abi=softfp */

#undef  TARGET_OS_CPP_BUILTINS
#define TARGET_OS_CPP_BUILTINS()			\
  do							\
    {							\
	builtin_define ("__QNX__");			\
	builtin_define ("__QNXNTO__");			\
	builtin_define ("__ELF__");			\
	builtin_define ("__ARM__");			\
	builtin_define ("__unix__");			\
	builtin_define ("__unix");			\
	builtin_define ("_QNX_SOURCE");			\
	if (c_dialect_cxx ())				\
	  {						\
	    builtin_define ("_HAS_C9X=1");		\
	    builtin_define ("_NO_CPP_INLINES=1");	\
	    builtin_define ("_HAS_GENERIC_TEMPLATES=0"); \
	  }						\
	builtin_assert ("system=qnx");			\
	builtin_assert ("system=qnxnto");		\
	builtin_assert ("system=nto");			\
	builtin_assert ("system=unix");			\
	if (TARGET_BIG_END)				\
	  builtin_define ("__BIGENDIAN__");		\
	else						\
	  builtin_define ("__LITTLEENDIAN__");		\
    }							\
  while (0)

#undef  THREAD_MODEL_SPEC
#define THREAD_MODEL_SPEC "posix"

#undef  STARTFILE_SPEC
#define STARTFILE_SPEC \
  "%{!shared: %{!symbolic: \
     %{pg:%R/armle-v7/lib/mcrt1.o} \
     %{!pg:%{p:%R/armle-v7/lib/mcrt1.o} %{!p:%R/armle-v7/lib/crt1.o}}}} \
   %R/armle-v7/lib/crti.o \
   %{shared|symbolic|pie:crtbeginS.o%s;:crtbegin.o%s}"

#undef  ENDFILE_SPEC
#define ENDFILE_SPEC \
  "%{shared|symbolic|pie:crtendS.o%s;:crtend.o%s} %R/armle-v7/lib/crtn.o"

#undef  LINK_SPEC
#define LINK_SPEC \
  "%{h*} %{v:-V} \
   %{static:-Bstatic} \
   %{shared:-shared} \
   %{symbolic:-Bsymbolic} \
   %{rdynamic:-export-dynamic} \
   %{G:-G} \
   %{Qy:} %{!Qn:-Qy} \
   -m armnto --target2=rel \
   -z max-page-size=4096 -z norelro --hash-style=sysv --no-warn-execstack \
   -L%R/armle-v7/lib -L%R/armle-v7/usr/lib \
   %{!shared: --dynamic-linker /usr/lib/ldqnx.so.2}"

#undef  LIB_SPEC
#define LIB_SPEC "%{!shared:%{!symbolic:-lc -l:libc.a}}"

#undef  LINK_SSP_SPEC
#define LINK_SSP_SPEC \
  "%{fstack-protector|fstack-protector-all|fstack-protector-strong|fstack-protector-explicit:-lssp}"

#define TARGET_POSIX_IO

#undef  WCHAR_TYPE
#define WCHAR_TYPE "unsigned int"
#undef  WCHAR_TYPE_SIZE
#define WCHAR_TYPE_SIZE 32

#undef  SIG_ATOMIC_TYPE
#define SIG_ATOMIC_TYPE "int"

#undef  INT8_TYPE
#define INT8_TYPE "signed char"
#undef  INT16_TYPE
#define INT16_TYPE "short int"
#undef  INT32_TYPE
#define INT32_TYPE "int"
#undef  INT64_TYPE
#define INT64_TYPE "long long int"
#undef  UINT8_TYPE
#define UINT8_TYPE "unsigned char"
#undef  UINT16_TYPE
#define UINT16_TYPE "short unsigned int"
#undef  UINT32_TYPE
#define UINT32_TYPE "unsigned int"
#undef  UINT64_TYPE
#define UINT64_TYPE "long long unsigned int"

#undef  INT_LEAST8_TYPE
#define INT_LEAST8_TYPE "signed char"
#undef  INT_LEAST16_TYPE
#define INT_LEAST16_TYPE "short int"
#undef  INT_LEAST32_TYPE
#define INT_LEAST32_TYPE "int"
#undef  INT_LEAST64_TYPE
#define INT_LEAST64_TYPE "long long int"
#undef  UINT_LEAST8_TYPE
#define UINT_LEAST8_TYPE "unsigned char"
#undef  UINT_LEAST16_TYPE
#define UINT_LEAST16_TYPE "short unsigned int"
#undef  UINT_LEAST32_TYPE
#define UINT_LEAST32_TYPE "unsigned int"
#undef  UINT_LEAST64_TYPE
#define UINT_LEAST64_TYPE "long long unsigned int"

#undef  INT_FAST8_TYPE
#define INT_FAST8_TYPE "signed char"
#undef  INT_FAST16_TYPE
#define INT_FAST16_TYPE "short int"
#undef  INT_FAST32_TYPE
#define INT_FAST32_TYPE "int"
#undef  INT_FAST64_TYPE
#define INT_FAST64_TYPE "long long int"
#undef  UINT_FAST8_TYPE
#define UINT_FAST8_TYPE "unsigned char"
#undef  UINT_FAST16_TYPE
#define UINT_FAST16_TYPE "short unsigned int"
#undef  UINT_FAST32_TYPE
#define UINT_FAST32_TYPE "unsigned int"
#undef  UINT_FAST64_TYPE
#define UINT_FAST64_TYPE "long long unsigned int"

#undef  INTPTR_TYPE
#define INTPTR_TYPE "int"
#undef  UINTPTR_TYPE
#define UINTPTR_TYPE "unsigned int"

#undef  TARGET_DEFAULT_CXA_ATEXIT
#define TARGET_DEFAULT_CXA_ATEXIT 1

#undef  ARM_DEFAULT_ABI
#define ARM_DEFAULT_ABI ARM_ABI_AAPCS_LINUX

/* Default to -mno-unaligned-access for QNX 6.5 SCTLR.A=1 unless user overrides. */
#undef  SUBTARGET_OVERRIDE_OPTIONS
#define SUBTARGET_OVERRIDE_OPTIONS			\
  do {							\
    if (!global_options_set.x_unaligned_access)		\
      {							\
	global_options.x_unaligned_access = 0;		\
	global_options_set.x_unaligned_access = 1;	\
      }							\
  } while (0)
