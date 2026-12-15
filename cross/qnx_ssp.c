/* Minimal Stack Smashing Protection (SSP) runtime for QNX Neutrino 6.5 armle-v7.
 * QNX 6.5 libc.so.3 does not export __stack_chk_guard / __stack_chk_fail, and
 * GCC is built with --disable-libssp. This archive satisfies -fstack-protector*
 * (linked automatically via LINK_SSP_SPEC -> -lssp) with zero impact on binaries
 * that do not enable stack protection.
 */
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

__attribute__((weak))
uintptr_t __stack_chk_guard = (uintptr_t)0x000aff0du;

__attribute__((constructor(101)))
static void __qnx_ssp_init(void) {
    struct timespec ts = {0, 0};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    uintptr_t mix = (uintptr_t)ts.tv_nsec ^ ((uintptr_t)ts.tv_sec << 16)
                  ^ ((uintptr_t)getpid() << 8) ^ (uintptr_t)&ts;
    mix ^= mix >> 13;
    mix *= 0x5bd1e995u;
    mix ^= mix >> 15;
    /* Keep a terminator NUL in the low byte (stops C-string overflows). */
    uintptr_t g = (mix & ~(uintptr_t)0xffu);
    __stack_chk_guard = g ? g : (uintptr_t)0x000aff0du;
}

__attribute__((weak, noreturn))
void __stack_chk_fail(void) {
    static const char msg[] = "*** stack smashing detected ***: terminated\n";
    (void)write(2, msg, sizeof(msg) - 1);
    abort();
}

__attribute__((visibility("hidden"), noreturn))
void __stack_chk_fail_local(void) {
    __stack_chk_fail();
}
