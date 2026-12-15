// Specific definitions for QNX 6.x  -*- C++ -*-
#ifndef _GLIBCXX_OS_DEFINES
#define _GLIBCXX_OS_DEFINES 1

#ifndef _QNX_SOURCE
#define _QNX_SOURCE 1
#endif

#ifndef _HAS_C9X
#define _HAS_C9X 1
#endif

#include <stddef.h>
typedef __SIZE_TYPE__ size_t;
typedef __PTRDIFF_TYPE__ ptrdiff_t;
#undef __SIZE_T
#undef __PTRDIFF_T
#undef __WCHAR_T

#define _NO_CPP_INLINES 1
#define _HAS_GENERIC_TEMPLATES 0
#define _GLIBCXX_NO_OBSOLETE_ISINF_ISNAN_DYNAMIC 1

#define _GTHREAD_USE_MUTEX_INIT_FUNC 1
#define _GTHREAD_USE_RECURSIVE_MUTEX_INIT_FUNC 1

#define __CORRECT_ISO_CPP_STRING_H_PROTO 1
#define __CORRECT_ISO_CPP_WCHAR_H_PROTO 1

#include <ctype.h>
#undef _UP
#undef _LO
#undef _DI
#undef _XD
#undef _SP
#undef _PU
#undef _CN
#undef _BB
#undef _XA
#undef _XS
#undef _XB

#undef isalnum
#undef isalpha
#undef iscntrl
#undef isdigit
#undef isgraph
#undef islower
#undef isprint
#undef ispunct
#undef isspace
#undef isupper
#undef isxdigit
#undef isblank
#undef tolower
#undef toupper

#define _GLIBCXX_USE_NANOSLEEP 1
#define _GLIBCXX_USE_SCHED_YIELD 1
#define _GLIBCXX_USE_C99_CTYPE_TR1 1
#define _GLIBCXX_HAVE_FENV_H 1
#define _GLIBCXX_USE_C99_FENV 1
#define _GLIBCXX_USE_C99_FENV_TR1 1

#endif
