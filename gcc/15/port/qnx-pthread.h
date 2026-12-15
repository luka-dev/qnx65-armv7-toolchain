// GCC include-fixed adapter for QNX 6.5 pthread.h.
// QNX defines _NTO_SYNC_NONRECURSIVE as 0x80000000 (unsigned int), while
// sync_t::__count is int. In C++11+, brace-initializing PTHREAD_MUTEX_INITIALIZER
// / PTHREAD_ONCE_INIT fails with -Wnarrowing (QNX already cast PTHREAD_COND_INITIALIZER
// to (int), but missed PTHREAD_MUTEX_INITIALIZER). C translation units are unchanged.
#pragma GCC system_header
#ifndef _QNX_GNU_PTHREAD_FIXED_H
#define _QNX_GNU_PTHREAD_FIXED_H
#include_next <pthread.h>

#ifdef __cplusplus
#ifdef PTHREAD_MUTEX_INITIALIZER
#undef PTHREAD_MUTEX_INITIALIZER
#define PTHREAD_MUTEX_INITIALIZER { (int)_NTO_SYNC_NONRECURSIVE, _NTO_SYNC_INITIALIZER }
#endif
#ifdef PTHREAD_MUTEX_WAKEUP_INITIALIZER
#undef PTHREAD_MUTEX_WAKEUP_INITIALIZER
#define PTHREAD_MUTEX_WAKEUP_INITIALIZER { (int)(_NTO_SYNC_NONRECURSIVE | _NTO_SYNC_WAKEUP), _NTO_SYNC_INITIALIZER }
#endif
#endif
#endif
