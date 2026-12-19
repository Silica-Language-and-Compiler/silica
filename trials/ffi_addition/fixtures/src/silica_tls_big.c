// Large static TLS for the dangerous-actor thread trials (app_dangerous_tls_*).
//
// glibc places a thread's static TLS block inside the thread's own stack mapping, so a program whose
// PT_TLS segment is as large as the stack the runtime asks for a dangerous actor's thread cannot
// create that thread: pthread_create returns EINVAL before any system call. macOS keeps TLS apart from
// the thread stack. Built three times with -DSILICA_TLS_BYTES=<N> into libsilica_tls_n0.a,
// libsilica_tls_n60000.a and libsilica_tls_n140000.a (the stdlib's console and sockets wrappers each
// carry a 64 KiB __thread receive buffer; linked together they exceed 128 KiB the same way).
#include <stdint.h>

#ifndef SILICA_TLS_BYTES
#define SILICA_TLS_BYTES 0
#endif

#if SILICA_TLS_BYTES > 0
static __thread uint8_t big[SILICA_TLS_BYTES];
#endif
static __thread int64_t small_counter;

// Returns x + 2 after touching this thread's TLS, so the linker keeps every byte of it. The TLS of a
// fresh thread starts zeroed, so the result does not depend on which thread runs the call.
int64_t silica_tls_touch(int64_t x) {
#if SILICA_TLS_BYTES > 0
	uint64_t i = (uint64_t)x % (uint64_t)SILICA_TLS_BYTES;
	big[i] = (uint8_t)(big[i] + 1);
	small_counter += (int64_t)big[i];
#else
	small_counter += 1;
#endif
	return x + 1 + small_counter;
}
