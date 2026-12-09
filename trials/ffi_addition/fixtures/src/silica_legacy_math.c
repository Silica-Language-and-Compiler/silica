#include <stdint.h>
#include <stddef.h>

int64_t silica_legacy_math_add_int64(int64_t left, int64_t right) {
    return left + right;
}

/* Recurses n deep on the caller's stack (the actor's runtime-managed stack when called from a
 * spawn_dangerous worker), returning the depth reached. volatile keeps the frames real. */
int64_t silica_legacy_math_recurse(int64_t n) {
    volatile int64_t pad[8];
    pad[0] = n;
    if (n <= 0) {
        return 0;
    }
    return silica_legacy_math_recurse(n - 1) + 1 + (pad[0] - n);
}

/* Chunk 15 phase 7 (FFI retention). silica_retain_keep keeps the pointer past the call: its sidecar
 * entry declares retains: [data_ptr], so the Silica caller must hand it an alloc_buf_retained buffer
 * (a node of the dangerous actor's state area, which never moves while the actor is pinned).
 * silica_retain_byte reads the kept bytes on a later dispatch. silica_call_only_sum is the contrasting
 * wrapper: it reads its buffer during the call only and keeps nothing. */
static const uint8_t *silica_retain_kept = 0;
static uint64_t silica_retain_kept_len = 0;

int64_t silica_retain_keep(const uint8_t *data, uint64_t len) {
    silica_retain_kept = data;
    silica_retain_kept_len = len;
    return (int64_t)len;
}

int64_t silica_retain_byte(int64_t index) {
    if (silica_retain_kept == 0 || index < 0 || (uint64_t)index >= silica_retain_kept_len) {
        return -1;
    }
    return (int64_t)silica_retain_kept[index];
}

int64_t silica_call_only_sum(const uint8_t *data, uint64_t len) {
    int64_t sum = 0;
    for (uint64_t i = 0; i < len; i++) {
        sum += (int64_t)data[i];
    }
    return sum;
}

/* ---- Chained-chunk trials (append to trials/ffi_addition/fixtures/src/silica_legacy_math.c) ---- */

/* Burns the caller's stack: every frame holds a 1,024-byte buffer that is filled through a volatile
 * function pointer (so the compiler cannot shrink it to the bytes touched) and read after the recursive
 * call (so the call is not a tail call). A frame is therefore at least 1,024 bytes on any target and a
 * 16 KiB or 4 KiB guard page cannot be stepped over. Returns depth. */
/* A byte fill of this file's own (no <string.h>: the Thumb-2 board fixture build has no C library headers). */
static void *silica_ffi_fill_bytes(void *dst, int value, size_t n) {
    volatile uint8_t *p = (volatile uint8_t *)dst;
    for (size_t i = 0; i < n; i++) {
        p[i] = (uint8_t)value;
    }
    return dst;
}

static void *(*volatile silica_ffi_fill)(void *, int, size_t) = silica_ffi_fill_bytes;

int64_t silica_ffi_stack_burn(int64_t depth) {
    uint8_t buf[1024];
    silica_ffi_fill(buf, (int)depth, sizeof buf);
    if (depth <= 0) {
        return 0;
    }
    int64_t r = silica_ffi_stack_burn(depth - 1);
    return r + 1 + (int64_t)(buf[0] - (uint8_t)depth);
}

/* Recurses depth frames of 1,024 bytes (filled the same way) and then writes through a null pointer: a
 * fault deep inside foreign frames. */
int64_t silica_ffi_fault_at_depth(int64_t depth) {
    uint8_t buf[1024];
    silica_ffi_fill(buf, 1, sizeof buf);
    if (depth <= 0) {
        volatile int *p = 0;
        *p = 7;
        return 0;
    }
    return silica_ffi_fault_at_depth(depth - 1) + (int64_t)buf[0];
}

/* Calls a null function pointer: the program counter becomes 0. The pointer is volatile so the call is
 * not folded away. The fetch from address 0 faults (SIGSEGV or SIGBUS) with pc 0. */
int64_t silica_ffi_call_null_function_pointer(int64_t unused) {
    int64_t (*volatile fn)(int64_t) = (int64_t (*)(int64_t))0;
    return fn(unused) + 1;
}

/* Eight int64 arguments, each in its own decimal digit: a + 10 b + 100 c + ... + 10^7 h. On AArch64
 * all eight are registers; on x86-64 the last two are stack words. */
int64_t silica_ffi_sum8(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f, int64_t g, int64_t h) {
    return a + 10 * b + 100 * c + 1000 * d + 10000 * e + 100000 * f + 1000000 * g + 10000000 * h;
}

/* Eight int64 arguments, answered as their exclusive or (app_foreign_chunk_trials/
 * dangerous_ffi_call_frame_cleared passes eight marker values through it). */
int64_t silica_ffi_xor8(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f, int64_t g, int64_t h) {
    return a ^ b ^ c ^ d ^ e ^ f ^ g ^ h;
}

/* Counts the 8-byte words in the 2,048 bytes below `data` (a buffer in the caller's frame) that hold one
 * of the marker values 7700000000000000001 .. 7700000000000000008. The words are read through a volatile
 * pointer so the reads below the buffer are made as written. Hosted targets only: the range is the
 * caller's stack chunk below its frame, inside the chunk's reserve. */
int64_t silica_ffi_count_marks_below(const uint8_t *data, uint64_t len) {
    const volatile int64_t *p = (const volatile int64_t *)((uintptr_t)data & ~(uintptr_t)7);
    int64_t count = 0;
    (void)len;
    for (int i = 1; i <= 256; i++) {
        int64_t v = p[-i];
        if (v >= 7700000000000000001LL && v <= 7700000000000000008LL) {
            count++;
        }
    }
    return count;
}

/* silica_ffi_xor8, then every caller-saved argument register past the first two is zeroed before the
 * return, so a marker passed in X2-X7 (AArch64; RDX, RCX, R8, R9 on x86-64) does not stay in a register
 * for the next foreign call's runtime frame to save (the -O2 leaf above returns with them untouched).
 * app_foreign_chunk_trials/dangerous_ffi_call_frame_cleared uses it as the marker call. */
int64_t silica_ffi_xor8_scrub(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f, int64_t g, int64_t h) {
    int64_t r = a ^ b ^ c ^ d ^ e ^ f ^ g ^ h;
#if defined(__aarch64__)
    __asm__ volatile("mov x2, xzr\n\tmov x3, xzr\n\tmov x4, xzr\n\tmov x5, xzr\n\tmov x6, xzr\n\tmov x7, xzr"
                     : "+r"(r) : : "x2", "x3", "x4", "x5", "x6", "x7");
#elif defined(__x86_64__)
    __asm__ volatile("xor %%edx, %%edx\n\txor %%ecx, %%ecx\n\txor %%r8d, %%r8d\n\txor %%r9d, %%r9d"
                     : "+r"(r) : : "rdx", "rcx", "r8", "r9");
#endif
    return r;
}

/* Retained-buffer slots (state_segments_addition retained-buffer trials). silica_retain_slot_add keeps
 * the pointer past the call (its sidecar entry declares retains: [data_ptr]); the other functions read
 * what was kept on later dispatches. A forgotten slot reads as -1. */
#define SILICA_RETAIN_SLOTS 4096
static const uint8_t *silica_retain_slot_ptr[SILICA_RETAIN_SLOTS];
static uint64_t silica_retain_slot_len[SILICA_RETAIN_SLOTS];
static int64_t silica_retain_slot_addr_seen[SILICA_RETAIN_SLOTS];
static int64_t silica_retain_slot_n = 0;

int64_t silica_retain_slot_add(const uint8_t *data, uint64_t len) {
    if (silica_retain_slot_n >= SILICA_RETAIN_SLOTS) {
        return -1;
    }
    silica_retain_slot_ptr[silica_retain_slot_n] = data;
    silica_retain_slot_len[silica_retain_slot_n] = len;
    silica_retain_slot_addr_seen[silica_retain_slot_n] = (int64_t)(intptr_t)data;
    return silica_retain_slot_n++;
}

int64_t silica_retain_slot_count(void) {
    return silica_retain_slot_n;
}

/* The program is about to let the state drop the buffer: C no longer holds it. */
int64_t silica_retain_slot_forget(int64_t i) {
    if (i < 0 || i >= silica_retain_slot_n) {
        return -1;
    }
    silica_retain_slot_ptr[i] = 0;
    return 0;
}

/* The address slot i was given when it was kept (still reported after a forget). */
int64_t silica_retain_slot_addr(int64_t i) {
    if (i < 0 || i >= silica_retain_slot_n) {
        return -1;
    }
    return silica_retain_slot_addr_seen[i];
}

/* Mismatches between slot i and the four bytes 11, 22, 33, 44; -1 when forgotten. */
int64_t silica_retain_slot_check4(int64_t i) {
    static const uint8_t want[4] = {11, 22, 33, 44};
    if (i < 0 || i >= silica_retain_slot_n || silica_retain_slot_ptr[i] == 0) {
        return -1;
    }
    if (silica_retain_slot_len[i] != 4) {
        return 1000;
    }
    int64_t bad = 0;
    for (int k = 0; k < 4; k++) {
        if (silica_retain_slot_ptr[i][k] != want[k]) {
            bad++;
        }
    }
    return bad;
}

/* 0 when the first byte of slot i is 7 and the last is 9; 1 otherwise; -1 when forgotten. */
int64_t silica_retain_slot_check_ends(int64_t i) {
    if (i < 0 || i >= silica_retain_slot_n || silica_retain_slot_ptr[i] == 0) {
        return -1;
    }
    uint64_t len = silica_retain_slot_len[i];
    if (len == 0) {
        return 1;
    }
    return (silica_retain_slot_ptr[i][0] == 7 && silica_retain_slot_ptr[i][len - 1] == 9) ? 0 : 1;
}

/* Slots 0 .. n-1 each hold 11, 22, 33, 44 and no two slots share an address: 0 when all of that
 * is true, otherwise the number of mismatching bytes plus the number of equal address pairs. */
int64_t silica_retain_slots_check4_all(int64_t n) {
    int64_t bad = 0;
    if (n > silica_retain_slot_n) {
        n = silica_retain_slot_n;
    }
    for (int64_t i = 0; i < n; i++) {
        int64_t c = silica_retain_slot_check4(i);
        bad += (c < 0) ? 1000 : c;
        for (int64_t j = i + 1; j < n; j++) {
            if (silica_retain_slot_ptr[i] == silica_retain_slot_ptr[j]) {
                bad++;
            }
        }
    }
    return bad;
}

/* Raw pointer-plus-length pairs among other parameters (wrapper specification §6.1-6.2): the Silica caller
 * supplies each pair as one string or buf argument. silica_ffi_scaled_sum: scale * (sum of the bytes) + bias. */
int64_t silica_ffi_scaled_sum(int64_t scale, const uint8_t *data, uint64_t len, int64_t bias) {
    int64_t sum = 0;
    for (uint64_t i = 0; i < len; i++) {
        sum += (int64_t)data[i];
    }
    return scale * sum + bias;
}

/* Two pairs: scale_a * (sum of a) + scale_b * (sum of b). */
int64_t silica_ffi_two_pairs(int64_t scale_a, const uint8_t *a, uint64_t a_len,
                             int64_t scale_b, const uint8_t *b, uint64_t b_len) {
    int64_t sum_a = 0;
    int64_t sum_b = 0;
    for (uint64_t i = 0; i < a_len; i++) {
        sum_a += (int64_t)a[i];
    }
    for (uint64_t i = 0; i < b_len; i++) {
        sum_b += (int64_t)b[i];
    }
    return scale_a * sum_a + scale_b * sum_b;
}

/* Six scalars, then the pair last (eight C parameters: on x86-64 the pair is two stack words):
 * a + 10 b + 100 c + 1000 d + 10000 e + 100000 f + 1000000 * (sum of the bytes) + 100000000 * len. */
int64_t silica_ffi_tail_pair(int64_t a, int64_t b, int64_t c, int64_t d, int64_t e, int64_t f,
                             const uint8_t *data, uint64_t len) {
    int64_t sum = 0;
    for (uint64_t i = 0; i < len; i++) {
        sum += (int64_t)data[i];
    }
    return a + 10 * b + 100 * c + 1000 * d + 10000 * e + 100000 * f + 1000000 * sum + 100000000 * (int64_t)len;
}

/* Board-sized pair at a non-first position (at most six 32-bit argument words: 1 + 1 + 2 + 1 = 5): a scalar, the
 * pair, then a scalar. scale * (sum of the bytes) + bias. */
int64_t silica_ffi_mid_pair_small(int32_t scale, const uint8_t *data, uint64_t len, int32_t bias) {
    int64_t sum = 0;
    for (uint64_t i = 0; i < len; i++) {
        sum += (int64_t)data[i];
    }
    return (int64_t)scale * sum + (int64_t)bias;
}
