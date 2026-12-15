// Locale support -*- C++ -*-
// Self-contained QNX 6.5 ctype_base masks (matches /usr/include/ctype.h
// without depending on the leaked _UP/_LO/... macros removed by os_defines.h).

namespace std _GLIBCXX_VISIBILITY(default)
{
_GLIBCXX_BEGIN_NAMESPACE_VERSION

  struct ctype_base
  {
    typedef const unsigned char*	__to_type;
    typedef short		mask;
    static const mask upper   = 0x002;	// _UP
    static const mask lower   = 0x010;	// _LO
    static const mask alpha   = 0x212;	// _LO | _UP | _XA
    static const mask digit   = 0x020;	// _DI
    static const mask xdigit  = 0x001;	// _XD
    static const mask space   = 0x144;	// _CN | _SP | _XS
    static const mask print   = 0x23e;	// _DI | _LO | _PU | _SP | _UP | _XA
    static const mask graph   = 0x23a;	// _DI | _LO | _PU | _UP | _XA
    static const mask cntrl   = 0x080;	// _BB
    static const mask punct   = 0x008;	// _PU
    static const mask alnum   = 0x232;	// _DI | _LO | _UP | _XA
    static const mask blank   = 0x400;	// _XB
  };

_GLIBCXX_END_NAMESPACE_VERSION
} // namespace
