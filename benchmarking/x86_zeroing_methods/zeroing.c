/* x86-64 zeroing methods benchmark: time to zero a buffer, per method, size and cache regime.
 * Linux x86-64, gcc, libc only. The clearing routines are GNU assembler in the file-scope asm below
 * (Intel syntax), so the file needs no -mavx2 and the binary still starts on a CPU without AVX2; each
 * method is run only when CPUID says the CPU has it. See README.md. */
#define _GNU_SOURCE
#include <cpuid.h>
#include <sched.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>

/* Every routine: rdi = address (64-byte aligned here), rsi = bytes (a multiple of 64). */
__asm__(
".text\n"
".intel_syntax noprefix\n"

/* (1) The runtime's claim clear (silica_rt_clear_claim): rep stosq. */
".globl zb_claim_stosq\n.p2align 4\nzb_claim_stosq:\n"
"  mov rcx, rsi\n  shr rcx, 3\n  xor eax, eax\n  rep stosq\n  ret\n"

/* (2) AVX2 aligned 256-bit stores, 64 bytes per turn. */
".globl zb_claim_avx2\n.p2align 4\nzb_claim_avx2:\n"
"  vpxor ymm0, ymm0, ymm0\n"
".Lzb_ca:\n"
"  vmovdqa YMMWORD PTR [rdi], ymm0\n  vmovdqa YMMWORD PTR [rdi+32], ymm0\n"
"  add rdi, 64\n  sub rsi, 64\n  jnz .Lzb_ca\n"
"  vzeroupper\n  ret\n"

/* (3) rep stosb (ERMS / FSRM). */
".globl zb_claim_stosb\n.p2align 4\nzb_claim_stosb:\n"
"  mov rcx, rsi\n  xor eax, eax\n  rep stosb\n  ret\n"

/* (4) SSE2 aligned 128-bit stores, 64 bytes per turn. */
".globl zb_claim_sse2\n.p2align 4\nzb_claim_sse2:\n"
"  pxor xmm0, xmm0\n"
".Lzb_cs:\n"
"  movdqa XMMWORD PTR [rdi], xmm0\n  movdqa XMMWORD PTR [rdi+16], xmm0\n"
"  movdqa XMMWORD PTR [rdi+32], xmm0\n  movdqa XMMWORD PTR [rdi+48], xmm0\n"
"  add rdi, 64\n  sub rsi, 64\n  jnz .Lzb_cs\n"
"  ret\n"

/* (5) The runtime's release clear (silica_rt_clear_release), instruction for instruction, labels
 * renamed. The NT threshold (release_clear_nt_min_bytes) is 256. */
".globl zb_rel_movnti\n.p2align 4\nzb_rel_movnti:\n"
"  lea r10, [rdi + rsi]\n  xor eax, eax\n  cmp rsi, 256\n  jae .Lzb_nt\n"
".Lzb_b:\n  cmp rdi, r10\n  jae .Lzb_ret\n  test dil, 7\n  jz .Lzb_8\n"
"  mov BYTE PTR [rdi], al\n  inc rdi\n  jmp .Lzb_b\n"
".Lzb_8:\n  lea r11, [rdi + 8]\n  cmp r11, r10\n  ja .Lzb_1\n"
"  mov QWORD PTR [rdi], rax\n  mov rdi, r11\n  jmp .Lzb_8\n"
".Lzb_1:\n  cmp rdi, r10\n  jae .Lzb_ret\n  mov BYTE PTR [rdi], al\n  inc rdi\n  jmp .Lzb_1\n"
".Lzb_ret:\n  ret\n"
".Lzb_nt:\n  test dil, 7\n  jz .Lzb_nt_8\n  mov BYTE PTR [rdi], al\n  inc rdi\n  jmp .Lzb_nt\n"
".Lzb_nt_8:\n  test dil, 63\n  jz .Lzb_nt_blocks\n  mov QWORD PTR [rdi], rax\n  add rdi, 8\n  jmp .Lzb_nt_8\n"
".Lzb_nt_blocks:\n  mov r11, r10\n  and r11, -64\n"
".Lzb_nt_loop:\n"
"  movnti QWORD PTR [rdi], rax\n  movnti QWORD PTR [rdi + 8], rax\n"
"  movnti QWORD PTR [rdi + 16], rax\n  movnti QWORD PTR [rdi + 24], rax\n"
"  movnti QWORD PTR [rdi + 32], rax\n  movnti QWORD PTR [rdi + 40], rax\n"
"  movnti QWORD PTR [rdi + 48], rax\n  movnti QWORD PTR [rdi + 56], rax\n"
"  add rdi, 64\n  cmp rdi, r11\n  jb .Lzb_nt_loop\n"
".Lzb_nt_t8:\n  lea r11, [rdi + 8]\n  cmp r11, r10\n  ja .Lzb_nt_t1\n"
"  mov QWORD PTR [rdi], rax\n  mov rdi, r11\n  jmp .Lzb_nt_t8\n"
".Lzb_nt_t1:\n  cmp rdi, r10\n  jae .Lzb_nt_fence\n  mov BYTE PTR [rdi], al\n  inc rdi\n  jmp .Lzb_nt_t1\n"
".Lzb_nt_fence:\n  sfence\n  ret\n"

/* (6) AVX2 non-temporal 256-bit stores + SFENCE. */
".globl zb_rel_avx2\n.p2align 4\nzb_rel_avx2:\n"
"  vpxor ymm0, ymm0, ymm0\n"
".Lzb_ra:\n"
"  vmovntdq YMMWORD PTR [rdi], ymm0\n  vmovntdq YMMWORD PTR [rdi+32], ymm0\n"
"  add rdi, 64\n  sub rsi, 64\n  jnz .Lzb_ra\n"
"  sfence\n  vzeroupper\n  ret\n"

/* (7) SSE2 non-temporal 128-bit stores + SFENCE. */
".globl zb_rel_sse2\n.p2align 4\nzb_rel_sse2:\n"
"  pxor xmm0, xmm0\n"
".Lzb_rs:\n"
"  movntdq XMMWORD PTR [rdi], xmm0\n  movntdq XMMWORD PTR [rdi+16], xmm0\n"
"  movntdq XMMWORD PTR [rdi+32], xmm0\n  movntdq XMMWORD PTR [rdi+48], xmm0\n"
"  add rdi, 64\n  sub rsi, 64\n  jnz .Lzb_rs\n"
"  sfence\n  ret\n"

/* (9) SSE2 cache-keeping 128-bit stores for a RELEASE clear (the same sequence as (4), no SFENCE),
 * to compare directly with (7) at the same size and regime. */
".globl zb_rel_sse2_keep\n.p2align 4\nzb_rel_sse2_keep:\n"
"  pxor xmm0, xmm0\n"
".Lzb_rk:\n"
"  movdqa XMMWORD PTR [rdi], xmm0\n  movdqa XMMWORD PTR [rdi+16], xmm0\n"
"  movdqa XMMWORD PTR [rdi+32], xmm0\n  movdqa XMMWORD PTR [rdi+48], xmm0\n"
"  add rdi, 64\n  sub rsi, 64\n  jnz .Lzb_rk\n"
"  ret\n"

/* (8) CLZERO per 64-byte line + SFENCE (AMD). CLZERO takes the line address in rax; encoded as
 * bytes 0F 01 FC so an older assembler needs no knowledge of it. */
".globl zb_rel_clzero\n.p2align 4\nzb_rel_clzero:\n"
"  mov rax, rdi\n"
".Lzb_rc:\n"
"  .byte 0x0f, 0x01, 0xfc\n"
"  add rax, 64\n  sub rsi, 64\n  jnz .Lzb_rc\n"
"  sfence\n  ret\n"

".att_syntax prefix\n"
);

typedef void (*clearfn)(void *, size_t);
extern void zb_claim_stosq(void *, size_t), zb_claim_avx2(void *, size_t), zb_claim_stosb(void *, size_t),
    zb_claim_sse2(void *, size_t), zb_rel_movnti(void *, size_t), zb_rel_avx2(void *, size_t),
    zb_rel_sse2(void *, size_t), zb_rel_clzero(void *, size_t), zb_rel_sse2_keep(void *, size_t);

/* ---- CPU features ---- */
static int has_avx2, has_clzero, has_erms, has_fsrm, is_amd;
static char cpu_model[64];

static void detect_cpu(void) {
    unsigned a, b, c, d;
    char vendor[13] = {0};
    __cpuid(0, a, b, c, d);
    unsigned maxleaf = a;
    memcpy(vendor, &b, 4); memcpy(vendor + 4, &d, 4); memcpy(vendor + 8, &c, 4);
    is_amd = strcmp(vendor, "AuthenticAMD") == 0;
    int osxsave = 0, avx = 0;
    if (maxleaf >= 1) { __cpuid(1, a, b, c, d); osxsave = (c >> 27) & 1; avx = (c >> 28) & 1; }
    int ymm_ok = 0;
    if (osxsave && avx) {
        unsigned lo, hi;
        __asm__ volatile("xgetbv" : "=a"(lo), "=d"(hi) : "c"(0));
        ymm_ok = (lo & 6) == 6;
    }
    if (maxleaf >= 7) {
        __cpuid_count(7, 0, a, b, c, d);
        has_avx2 = ymm_ok && ((b >> 5) & 1);
        has_erms = (b >> 9) & 1;
        has_fsrm = (d >> 4) & 1;
    }
    __cpuid(0x80000000, a, b, c, d);
    unsigned maxext = a;
    if (maxext >= 0x80000008) { __cpuid(0x80000008, a, b, c, d); has_clzero = is_amd && (b & 1); }
    if (maxext >= 0x80000004) {
        unsigned r[12];
        for (unsigned i = 0; i < 3; i++) __cpuid(0x80000002 + i, r[i*4], r[i*4+1], r[i*4+2], r[i*4+3]);
        memcpy(cpu_model, r, 48);
        cpu_model[48] = 0;
        char *p = cpu_model; while (*p == ' ') p++;
        memmove(cpu_model, p, strlen(p) + 1);
    } else strcpy(cpu_model, vendor);
}

/* ---- timing and stats ---- */
static double now_ns(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec * 1e9 + (double)t.tv_nsec;
}
static int cmpd(const void *x, const void *y) { double a = *(const double *)x, b = *(const double *)y; return (a > b) - (a < b); }

static size_t REPEATS = 7, COLD_MIB = 256;
static unsigned char *arena;
static size_t arena_bytes;
static volatile unsigned char sink;

/* A cell: f1 alone (single method), or f1 (claim), one byte per 4 KiB written, f2 (release). */
typedef struct { const char *name; clearfn f1, f2; int needs; } cell_t;
enum { N_ALWAYS, N_AVX2, N_CLZERO, N_ERMS, N_AVX2_CLZERO, N_CLZERO_ONLY };
static const char *skip_note[] = {"", "no AVX2", "no CLZERO (AMD only)", "no ERMS", "no AVX2 or CLZERO", "no CLZERO"};

static int supported(int needs) {
    switch (needs) {
    case N_ALWAYS: return 1;
    case N_AVX2: return has_avx2;
    case N_CLZERO: return has_clzero;
    case N_ERMS: return has_erms;
    case N_AVX2_CLZERO: return has_avx2 && has_clzero;
    }
    return 0;
}

static inline void poke(unsigned char *p, size_t s) {
    for (size_t o = 0; o < s; o += 4096) ((volatile unsigned char *)p)[o] = 1;
}
static inline void run_one(const cell_t *c, unsigned char *p, size_t s) {
    c->f1(p, s);
    if (c->f2) { poke(p, s); c->f2(p, s); }
}

static void dirty(unsigned char v) { memset(arena, v, arena_bytes); }

/* Once per cell, outside the timed region: the buffer really ends all zero and nothing outside it
 * was touched (64-byte guards each side). */
static void verify(const cell_t *c, size_t s) {
    unsigned char *p = arena + 4096;
    memset(p - 64, 0xA5, s + 128);
    run_one(c, p, s);
    for (size_t i = 0; i < s; i++)
        if (p[i]) { fprintf(stderr, "VERIFY FAILED: %s size %zu: byte %zu = 0x%02x\n", c->name, s, i, p[i]); exit(3); }
    for (int i = 1; i <= 64; i++)
        if (p[-i] != 0xA5 || p[s - 1 + i] != 0xA5) { fprintf(stderr, "VERIFY FAILED: %s size %zu: wrote outside the buffer\n", c->name, s); exit(3); }
}

/* ns per clear for REPEATS repeats into out[]. */
static void measure(const cell_t *c, size_t s, int cold, double *out) {
    if (!cold) {
        unsigned char *p = arena + 4096;
        memset(p, 0xA5, s);
        run_one(c, p, s);
        size_t n = 64;
        for (;;) {                         /* grow the batch until it takes >= 10 ms */
            double t0 = now_ns();
            for (size_t i = 0; i < n; i++) run_one(c, p, s);
            if (now_ns() - t0 >= 10e6) break;
            n *= 2;
        }
        for (size_t r = 0; r < REPEATS; r++) {
            double t0 = now_ns();
            for (size_t i = 0; i < n; i++) run_one(c, p, s);
            double t1 = now_ns();
            sink = p[0];
            out[r] = (t1 - t0) / (double)n;
        }
    } else {
        size_t nbuf = arena_bytes / s;
        for (size_t r = 0; r < REPEATS + 1; r++) {   /* repeat 0 is a discarded first pass */
            dirty((unsigned char)(0xA5 ^ r));        /* untimed: pages present, lines dirty and non-zero */
            double t0 = now_ns();
            for (size_t b = 0; b < nbuf; b++) run_one(c, arena + b * s, s);
            double t1 = now_ns();
            sink = arena[0];
            if (r) out[r - 1] = (t1 - t0) / (double)nbuf;
        }
    }
}

typedef struct { const char *name; int cold; size_t size; double med, min, max; int ran; } row_t;

static void pick_cpu(void) {
    cpu_set_t set; int cpu = -1;
    const char *e = getenv("ZB_CPU");
    if (e) cpu = atoi(e);
    else if (sched_getaffinity(0, sizeof set, &set) == 0) {
        int first = -1, second = -1;
        for (int i = 0; i < CPU_SETSIZE; i++) if (CPU_ISSET(i, &set)) { if (first < 0) first = i; else if (second < 0) { second = i; break; } }
        cpu = second >= 0 ? second : first;   /* avoid the first CPU, where interrupts tend to land */
    }
    CPU_ZERO(&set); CPU_SET(cpu, &set);
    if (sched_setaffinity(0, sizeof set, &set) != 0) { perror("sched_setaffinity"); exit(2); }
    printf("# pinned to CPU %d (ZB_CPU overrides)\n", cpu);
}

int main(void) {
    detect_cpu();
    if (getenv("ZB_REPEATS")) REPEATS = (size_t)atoi(getenv("ZB_REPEATS"));
    if (getenv("ZB_COLD_MIB")) COLD_MIB = (size_t)atoi(getenv("ZB_COLD_MIB"));
    if (REPEATS < 1) REPEATS = 1;
    printf("# x86-64 zeroing methods\n# cpu: %s\n# features: avx2=%d clzero=%d erms=%d fsrm=%d (vendor amd=%d)\n",
           cpu_model, has_avx2, has_clzero, has_erms, has_fsrm, is_amd);
    pick_cpu();
    printf("# repeats per cell: %zu (median, min, max); cold working set: %zu MiB; sizes in bytes\n", REPEATS, COLD_MIB);

    static size_t sizes[64] = {256, 4096, 8192, 65536, 262144, 1048576, 16777216};
    int NS = 7;
    if (getenv("ZB_SIZES")) {
        /* Comma- or space-separated byte counts. Each must be a positive multiple of 64 (the assembler
         * loops step 64 bytes) and at most 16 MiB (the arena guarantee). */
        const char *e = getenv("ZB_SIZES");
        NS = 0;
        while (*e) {
            while (*e == ',' || *e == ' ' || *e == '\t') e++;
            if (!*e) break;
            char *end;
            long long v = strtoll(e, &end, 10);
            if (end == e || (*end && *end != ',' && *end != ' ' && *end != '\t') || v <= 0 || v % 64 != 0 || v > 16777216) {
                fprintf(stderr, "ZB_SIZES: bad size near \"%s\": each size must be a positive multiple of 64 bytes, at most 16777216\n", e);
                return 2;
            }
            if (NS == 64) { fprintf(stderr, "ZB_SIZES: more than 64 sizes\n"); return 2; }
            sizes[NS++] = (size_t)v;
            e = end;
        }
        if (NS == 0) { fprintf(stderr, "ZB_SIZES: no sizes given\n"); return 2; }
    }
    arena_bytes = COLD_MIB << 20;
    if (arena_bytes < ((size_t)16 << 20) + 8192) arena_bytes = ((size_t)16 << 20) + 8192;
    arena = mmap(0, arena_bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (arena == MAP_FAILED) { perror("mmap"); return 2; }
    memset(arena, 0xA5, arena_bytes);

    static const cell_t cells[] = {
        {"1 claim rep_stosq (baseline)", zb_claim_stosq, 0, N_ALWAYS},
        {"2 claim avx2_vmovdqa", zb_claim_avx2, 0, N_AVX2},
        {"3 claim rep_stosb", zb_claim_stosb, 0, N_ERMS},
        {"4 claim sse2_movdqa", zb_claim_sse2, 0, N_ALWAYS},
        {"5 release movnti_x8 (baseline)", zb_rel_movnti, 0, N_ALWAYS},
        {"6 release avx2_vmovntdq", zb_rel_avx2, 0, N_AVX2},
        {"7 release sse2_movntdq", zb_rel_sse2, 0, N_ALWAYS},
        {"8 release clzero", zb_rel_clzero, 0, N_CLZERO},
        {"9 release sse2_movdqa", zb_rel_sse2_keep, 0, N_ALWAYS},
        {"combined 1+5 (baseline)", zb_claim_stosq, zb_rel_movnti, N_ALWAYS},
        {"combined 2+6", zb_claim_avx2, zb_rel_avx2, N_AVX2},
        {"combined 2+8", zb_claim_avx2, zb_rel_clzero, N_AVX2_CLZERO},
        {"combined 1+8", zb_claim_stosq, zb_rel_clzero, N_CLZERO},
    };
    const int NC = (int)(sizeof cells / sizeof cells[0]);
    int skipped[32] = {0};
    for (int i = 0; i < NC; i++)
        if (!supported(cells[i].needs)) {
            skipped[i] = 1;
            printf("# SKIPPED %s: %s on this CPU\n", cells[i].name, skip_note[cells[i].needs]);
        }
    if (has_fsrm) printf("# note: FSRM present: rep stosb is fast even for short sizes\n");

    row_t *rows = calloc((size_t)NC * NS * 2, sizeof(row_t));
    int nrows = 0;
    printf("method\tregime\tsize_bytes\tmedian_ns\tmin_ns\tmax_ns\tGB_per_s\n");
    fflush(stdout);
    double *v = malloc(REPEATS * sizeof(double));
    for (int ci = 0; ci < NC; ci++) {
        if (skipped[ci]) continue;
        for (int si = 0; si < NS; si++) {
            size_t s = sizes[si];
            verify(&cells[ci], s);
            for (int cold = 0; cold < 2; cold++) {
                fprintf(stderr, "%s %s %zu\n", cells[ci].name, cold ? "COLD" : "WARM", s);
                measure(&cells[ci], s, cold, v);
                qsort(v, REPEATS, sizeof(double), cmpd);
                double med = (REPEATS & 1) ? v[REPEATS / 2] : (v[REPEATS / 2 - 1] + v[REPEATS / 2]) / 2;
                row_t *r = &rows[nrows++];
                r->name = cells[ci].name; r->cold = cold; r->size = s;
                r->med = med; r->min = v[0]; r->max = v[REPEATS - 1]; r->ran = ci;
                printf("%s\t%s\t%zu\t%.1f\t%.1f\t%.1f\t%.3f\n", r->name, cold ? "COLD" : "WARM", s,
                       r->med, r->min, r->max, (double)s / r->med);
                fflush(stdout);
            }
        }
    }

    /* Summary: per size and regime, the fastest of each family and its speedup over the baseline
     * (baseline median / best median; 1.00x means the baseline is the best). */
    printf("\n# SUMMARY (speedup = baseline median ns / best median ns; > 1 means faster than the baseline)\n");
    static const struct { const char *label; int lo, hi, base; } fam[] = {
        {"claim-style  ", 0, 3, 0}, {"release-style", 4, 8, 4}, {"claim+release", 9, 12, 9}};
    for (int cold = 0; cold < 2; cold++)
        for (int si = 0; si < NS; si++) {
            for (int f = 0; f < 3; f++) {
                row_t *best = 0, *base = 0;
                for (int i = 0; i < nrows; i++) {
                    row_t *r = &rows[i];
                    if (r->cold != cold || r->size != sizes[si] || r->ran < fam[f].lo || r->ran > fam[f].hi) continue;
                    if (!best || r->med < best->med) best = r;
                    if (r->ran == fam[f].base) base = r;
                }
                if (best && base)
                    printf("# %s %6zu B  %-30s %10.1f ns  %.2fx baseline (%.1f ns)\n", cold ? "COLD" : "WARM",
                           sizes[si], best->name, best->med, base->med / best->med, base->med);
            }
        }
    printf("# Medians of %zu repeats; one CPU model only: see README.md before drawing conclusions.\n", REPEATS);
    return 0;
}
