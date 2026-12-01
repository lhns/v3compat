// fma_inline: the scalar FMA forms (vf{,n}m{add,sub}{132,213,231}{sd,ss}, xmm destination) against silicon.
//   fma_inline gen FILE [SEED]    natively: runs every case and records the results (needs FMA; exit 77 without)
//   fma_inline check FILE [SEED]  under the client, inline and with V3COMPAT_HELPERS_ONLY=1: every record must match
//   fma_inline segv        a memory source on an unmapped page: SIGSEGV at the instruction, every register intact
//   fma_inline fpe         an unmasked exception from a signalling NaN: SIGFPE at the instruction, every register intact
// A record is the whole ymm result (the destination's upper half must be zeroed, the kept upper bits of the low half
// preserved), the whole MXCSR, and for an unmasked exception the SIGFPE's si_code and MXCSR. Operands sit at each
// guard boundary of the inline path (just inside and outside every range), with zero, denormal, infinite, NaN and
// midpoint values, random normal values and addends that cancel the product; MXCSR varies (masks, rounding, PE set
// and clear, FTZ, DAZ, each exception unmasked); the elements above element 0 of every source and the destination
// hold SNaNs, denormals and huge values. Shapes: distinct registers, memory source, destination equal to a source,
// all three the same register, and a memory source addressed through rcx. ymm3..ymm15 and rcx must come back intact.
#define _GNU_SOURCE
#include <setjmp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <ucontext.h>
#include <unistd.h>

uint32_t dflt_mxcsr = 0x1f80;
#define MARK 0x1234567890abcdefull

// stub(in, out, mem, scr): ymm0 = in[0..32) (destination), ymm1 = in[32..64), ymm2 = in[64..96), MXCSR = in[96..100),
// ymm3..15 = scr; out: ymm result 0..32, MXCSR 32, rcx 40, ymm3..15 64..480.
#define LOAD_SCR                                                                                          \
    "vmovdqu 0(%rcx), %ymm3\nvmovdqu 32(%rcx), %ymm4\nvmovdqu 64(%rcx), %ymm5\nvmovdqu 96(%rcx), %ymm6\n"    \
    "vmovdqu 128(%rcx), %ymm7\nvmovdqu 160(%rcx), %ymm8\nvmovdqu 192(%rcx), %ymm9\nvmovdqu 224(%rcx), %ymm10\n" \
    "vmovdqu 256(%rcx), %ymm11\nvmovdqu 288(%rcx), %ymm12\nvmovdqu 320(%rcx), %ymm13\nvmovdqu 352(%rcx), %ymm14\n" \
    "vmovdqu 384(%rcx), %ymm15\n"
#define STORE_SCR                                                                                         \
    "vmovdqu %ymm3, 64(%rsi)\nvmovdqu %ymm4, 96(%rsi)\nvmovdqu %ymm5, 128(%rsi)\nvmovdqu %ymm6, 160(%rsi)\n"  \
    "vmovdqu %ymm7, 192(%rsi)\nvmovdqu %ymm8, 224(%rsi)\nvmovdqu %ymm9, 256(%rsi)\nvmovdqu %ymm10, 288(%rsi)\n" \
    "vmovdqu %ymm11, 320(%rsi)\nvmovdqu %ymm12, 352(%rsi)\nvmovdqu %ymm13, 384(%rsi)\nvmovdqu %ymm14, 416(%rsi)\n" \
    "vmovdqu %ymm15, 448(%rsi)\n"
#define STUB(name, setrcx, insn, res)                                                                     \
    __asm__(".text\n.globl " #name "\n.type " #name ",@function\n" #name ":\n"                            \
            "vmovdqu 0(%rdi), %ymm0\nvmovdqu 32(%rdi), %ymm1\nvmovdqu 64(%rdi), %ymm2\n" LOAD_SCR         \
            "ldmxcsr 96(%rdi)\n" setrcx insn "\nstmxcsr 32(%rsi)\nldmxcsr dflt_mxcsr(%rip)\n"            \
            "vmovdqu %" res ", 0(%rsi)\nmov %rcx, 40(%rsi)\n" STORE_SCR "ret\n");                         \
    void name(const uint8_t *, uint8_t *, const void *, const uint8_t *)
#define SETM "movabs $0x1234567890abcdef, %rcx\n"
#define SETP "mov %rdx, %rcx\n"
#define FORMS(X) X(vfmadd132) X(vfmadd213) X(vfmadd231) X(vfmsub132) X(vfmsub213) X(vfmsub231)           \
    X(vfnmadd132) X(vfnmadd213) X(vfnmadd231) X(vfnmsub132) X(vfnmsub213) X(vfnmsub231)
#define SHAPES(n, sfx)                                                                                    \
    STUB(t_##n##sfx##_r, SETM, #n #sfx " %xmm2, %xmm1, %xmm0", "ymm0");                                   \
    STUB(t_##n##sfx##_m, SETM, #n #sfx " (%rdx), %xmm1, %xmm0", "ymm0");                                  \
    STUB(t_##n##sfx##_a, SETM, #n #sfx " %xmm2, %xmm1, %xmm1", "ymm1");                                   \
    STUB(t_##n##sfx##_b, SETM, #n #sfx " %xmm2, %xmm1, %xmm2", "ymm2");                                   \
    STUB(t_##n##sfx##_c, SETM, #n #sfx " %xmm1, %xmm1, %xmm1", "ymm1");                                   \
    STUB(t_##n##sfx##_p, SETP, #n #sfx " (%rcx), %xmm1, %xmm0", "ymm0")
#define DEF(n) SHAPES(n, sd); SHAPES(n, ss);
FORMS(DEF)

typedef void (*stub_t)(const uint8_t *, uint8_t *, const void *, const uint8_t *);
enum { S_R, S_M, S_A, S_B, S_C, S_P, NSHAPE };
typedef struct { const char *name; int order, dbl; stub_t fn[NSHAPE]; } form_t;
#define ROW(n, o) \
    {#n "sd", o, 1, {t_##n##sd_r, t_##n##sd_m, t_##n##sd_a, t_##n##sd_b, t_##n##sd_c, t_##n##sd_p}}, \
    {#n "ss", o, 0, {t_##n##ss_r, t_##n##ss_m, t_##n##ss_a, t_##n##ss_b, t_##n##ss_c, t_##n##ss_p}},
static const form_t forms[] = {
    ROW(vfmadd132, 0) ROW(vfmadd213, 1) ROW(vfmadd231, 2) ROW(vfmsub132, 0) ROW(vfmsub213, 1) ROW(vfmsub231, 2)
    ROW(vfnmadd132, 0) ROW(vfnmadd213, 1) ROW(vfnmadd231, 2) ROW(vfnmsub132, 0) ROW(vfnmsub213, 1) ROW(vfnmsub231, 2)
};
#define NFORM ((int)(sizeof forms / sizeof forms[0]))
static const char *shape_name[NSHAPE] = {"reg", "mem", "dst=vvvv", "dst=rm", "all-same", "mem[rcx]"};

static uint64_t rs = 88172645463325252ull, seed;
static uint64_t rnd(void) { rs ^= rs << 13; rs ^= rs >> 7; rs ^= rs << 17; return rs * 0x2545F4914F6CDD1Dull; }

#define P2D(k) ((uint64_t)((k) + 1023) << 52)
#define P2S(k) ((uint64_t)((k) + 127) << 23)
static const uint64_t specd[] = {
    0, 1ull << 63, P2D(0), P2D(0) | 1ull << 63, 0x3ff8000000000000ull, 0x3ff0000000000001ull, 0x3fefffffffffffffull,
    0x4008000000000000ull, 0x3fb999999999999aull, P2D(1), P2D(-1), P2D(-52), P2D(-53), P2D(-54),
    P2D(-400), P2D(-400) - 1, P2D(401) - 1, P2D(401), P2D(-399), P2D(400), P2D(-800), P2D(-800) - 1, P2D(801) - 1, P2D(801),
    P2D(-799), P2D(800), P2D(-1022), 0x000fffffffffffffull, 1, 0x7fefffffffffffffull, 0x7ff0000000000000ull,
    0xfff0000000000000ull, 0x7ff8000000000000ull, 0x7ff0000000000001ull, 0xfff8000000000001ull,
};
static const uint64_t specs[] = {
    0, 0x80000000u, P2S(0), P2S(0) | 0x80000000u, 0x3fc00000u, 0x3f800001u, 0x3f7fffffu, 0x40400000u, 0x3dcccccdu,
    P2S(1), P2S(-24), P2S(-23), P2S(-25), P2S(-125), P2S(-125) - 1, P2S(-126), P2S(-126) - 1, P2S(-126) + 1,
    P2S(127), 0x7f7fffffu, 0x7f7ffffeu, 0x7f800000u, 0xff800000u, 0x7fc00000u, 0x7f800001u, 0xffc00001u,
    0x007fffffu, 1, 0x00800001u, P2S(100), P2S(-100), P2S(126), 0x4b800000u, 0x4b000001u,
};
#define NSPEC(a) ((int)(sizeof(a) / sizeof((a)[0])))
static const int gridd[] = {0, 2, 5, 6, 14, 15, 16, 17, 20, 22, 23, 27, 29, 31, 33, 34};   // indices into specd
static const int grids[] = {0, 2, 3, 5, 9, 10, 13, 17, 18, 21, 23, 25, 28, 29};              // indices into specs

static uint64_t rand_normal(int dbl, int elo, int ehi) {
    uint64_t sign = rnd() & 1;
    int e = elo + (int)(rnd() % (uint64_t)(ehi - elo + 1));
    if (dbl) return sign << 63 | (uint64_t)(e + 1023) << 52 | (rnd() & ((1ull << 52) - 1));
    return sign << 31 | (uint64_t)(e + 127) << 23 | (rnd() & ((1u << 23) - 1));
}
static uint64_t pick(int dbl, int wide) {
    uint64_t r = rnd();
    switch (r % 8) {
    case 0: case 1: return dbl ? specd[(r >> 8) % NSPEC(specd)] : specs[(r >> 8) % NSPEC(specs)];
    case 2: {   // a small integer: exact results
        uint64_t v = (r >> 8) % 2001;
        if (dbl) { double d = (double)(int)v - 1000; uint64_t b; memcpy(&b, &d, 8); return b; }
        float f = (float)((int)v - 1000); uint32_t b; memcpy(&b, &f, 4); return b;
    }
    default: return dbl ? rand_normal(1, wide ? -830 : -420, wide ? 830 : 420) : rand_normal(0, -130, 130);
    }
}
// Elements above 0: the values that would raise flags if arithmetic touched them.
static uint64_t weird64(void) {
    static const uint64_t w[] = {0x7ff0000000000001ull, 0x7ff8000000000001ull, 1, 0x000fffffffffffffull, 0x7fefffffffffffffull,
                                 0x7ff0000000000000ull, 0, 0xfff0000000000001ull};
    return (rnd() & 1) ? rnd() : w[rnd() % 8];
}
static void fill(uint8_t *v, int dbl, uint64_t e0) {
    for (int i = 0; i < 32; i += 8) { uint64_t w = weird64(); memcpy(v + i, &w, 8); }
    if (dbl) memcpy(v, &e0, 8); else memcpy(v, &e0, 4);
}

// The operand set: p*q + r (the product's factors p and q, the addend r), placed by the form's order.
typedef struct { uint8_t in[104]; uint8_t mem[8]; } cas_t;
static void mk_case(cas_t *c, const form_t *f, int dbl, uint64_t p, uint64_t q, uint64_t r, uint32_t mx) {
    memset(c, 0, sizeof *c);
    uint64_t dst, a, b;   // c (the old destination), a (vvvv), b (rm)
    if (f->order == 0) { dst = p; b = q; a = r; }
    else if (f->order == 1) { a = p; dst = q; b = r; }
    else { a = p; b = q; dst = r; }
    fill(c->in, dbl, dst); fill(c->in + 32, dbl, a); fill(c->in + 64, dbl, b);
    memcpy(c->in + 96, &mx, 4);
    memcpy(c->mem, &b, 8);
}

static const uint32_t mxl[] = {0x1f80, 0x1fa0, 0x9fa0, 0x1fe0, 0x3fa0, 0x5fa0, 0x7fa0, 0x1fbf, 0x1f9f, 0x1f00, 0x1e80,
                               0x1d80, 0x1b80, 0x1780, 0x0f80, 0x0fa0, 0x1f20};
static uint32_t pick_mx(void) { uint64_t r = rnd(); return (r % 4) ? 0x1fa0 : mxl[(r >> 8) % NSPEC(mxl)]; }

static uint8_t pat[13 * 32];
static uint8_t *page;
static sigjmp_buf jb;
static volatile int sig_code;
static volatile uint32_t sig_mx;
static void on_fpe(int s, siginfo_t *si, void *u) {
    (void)s;
    ucontext_t *uc = u;
    sig_code = si->si_code;
    sig_mx = uc->uc_mcontext.fpregs->mxcsr;
    siglongjmp(jb, 1);
}

typedef struct { uint32_t code, mx; uint8_t res[32]; } rec_t;
static int bad_env;
static void run(const form_t *f, int shape, const cas_t *c, rec_t *r) {
    uint8_t out[480 + 32] __attribute__((aligned(32)));
    memset(out, 0, sizeof out);
    memset(r, 0, sizeof *r);
    const int sz = f->dbl ? 8 : 4;
    uint8_t *mem = page + 4096 - sz;   // the next page is PROT_NONE
    memcpy(mem, c->mem, sz);
    sig_code = 0;
    if (sigsetjmp(jb, 1) == 0) {
        f->fn[shape](c->in, out, mem, pat);
    } else {
        __asm__ volatile("ldmxcsr %0" : : "m"(dflt_mxcsr));
        r->code = (uint32_t)sig_code;
        r->mx = sig_mx;
        return;
    }
    memcpy(r->res, out, 32);
    memcpy(&r->mx, out + 32, 4);
    uint64_t rcx;
    memcpy(&rcx, out + 40, 8);
    if (memcmp(out + 64, pat, sizeof pat) != 0 || rcx != (shape == S_P ? (uint64_t)mem : MARK)) {
        printf("FAIL %s %s: ymm3..15 or rcx not preserved (rcx %016llx)\n", f->name, shape_name[shape], (unsigned long long)rcx);
        bad_env = 1;
    }
}

static void hex(const uint8_t *p, int n) { for (int i = n - 1; i >= 0; i--) printf("%02x", p[i]); }

// Calls cb(f, shape, case) for every case in a fixed order.
typedef void (*cb_t)(const form_t *, int, const cas_t *, int);
static void cases(cb_t cb) {
    rs = 88172645463325252ull ^ (seed * 0x9e3779b97f4a7c15ull);
    for (int fi = 0; fi < NFORM; fi++) {
        const form_t *f = &forms[fi];
        int dbl = f->dbl;
        for (int shape = 0; shape < NSHAPE; shape++) {
            cas_t c;
            if (shape == S_R) {   // the grid, PE set; then random operands with every MXCSR
                int n = dbl ? NSPEC(gridd) : NSPEC(grids);
                for (int i = 0; i < n; i++)
                    for (int j = 0; j < n; j++)
                        for (int k = 0; k < n; k++) {
                            uint64_t p = dbl ? specd[gridd[i]] : specs[grids[i]], q = dbl ? specd[gridd[j]] : specs[grids[j]],
                                     r = dbl ? specd[gridd[k]] : specs[grids[k]];
                            mk_case(&c, f, dbl, p, q, r, 0x1fa0);
                            cb(f, shape, &c, 0);
                        }
            }
            int nr = shape == S_R ? 1500 : 400;
            for (int i = 0; i < nr; i++) {
                uint64_t p = pick(dbl, 0), q = pick(dbl, 0), r = pick(dbl, 1);
                if (i % 6 == 5 && dbl) {   // an addend that cancels the product
                    double x, y; memcpy(&x, &p, 8); memcpy(&y, &q, 8);
                    double m = -(x * y); memcpy(&r, &m, 8);
                    if (rnd() & 1) r += rnd() % 5 - 2;   // a few ulp off
                } else if (i % 6 == 5) {
                    float x, y; uint32_t pp = (uint32_t)p, qq = (uint32_t)q; memcpy(&x, &pp, 4); memcpy(&y, &qq, 4);
                    float m = -(x * y); uint32_t rr; memcpy(&rr, &m, 4); r = rr + (rnd() & 1 ? rnd() % 5 - 2 : 0);
                }
                mk_case(&c, f, dbl, p, q, r, pick_mx());
                cb(f, shape, &c, 1);
            }
        }
    }
}

static FILE *fp;
static long ncase, nbad;
static int checking;
static void cb_run(const form_t *f, int shape, const cas_t *c, int rnd_part) {
    (void)rnd_part;
    rec_t r, ref;
    run(f, shape, c, &r);
    ncase++;
    if (!checking) { fwrite(&r, sizeof r, 1, fp); return; }
    if (fread(&ref, sizeof ref, 1, fp) != 1) { printf("FAIL: reference too short\n"); exit(1); }
    if (memcmp(&r, &ref, sizeof r) != 0) {
        if (nbad++ < 12) {
            uint32_t mx; memcpy(&mx, c->in + 96, 4);
            printf("MISMATCH %s %s mxcsr_in=%05x\n  dst=", f->name, shape_name[shape], mx);
            hex(c->in, 16); printf("\n  vvvv="); hex(c->in + 32, 16); printf("\n  rm="); hex(c->in + 64, 16);
            printf("\n  want code=%u mxcsr=%05x ", ref.code, ref.mx); hex(ref.res, 32);
            printf("\n  got  code=%u mxcsr=%05x ", r.code, r.mx); hex(r.res, 32); printf("\n");
        }
    }
}

// ---- segv ----
static uint8_t spat[(16 * 32) + 16 * 8] __attribute__((aligned(32)));
extern char segv_at[];
#define SEGV_STUB(name, insn)                                                                              \
    __asm__(".text\n.globl " #name "\n.type " #name ",@function\n" #name ":\n"                             \
            "vmovdqu 0(%rdi), %ymm0\nvmovdqu 32(%rdi), %ymm1\nvmovdqu 64(%rdi), %ymm2\nvmovdqu 96(%rdi), %ymm3\n"   \
            "vmovdqu 128(%rdi), %ymm4\nvmovdqu 160(%rdi), %ymm5\nvmovdqu 192(%rdi), %ymm6\nvmovdqu 224(%rdi), %ymm7\n" \
            "vmovdqu 256(%rdi), %ymm8\nvmovdqu 288(%rdi), %ymm9\nvmovdqu 320(%rdi), %ymm10\nvmovdqu 352(%rdi), %ymm11\n" \
            "vmovdqu 384(%rdi), %ymm12\nvmovdqu 416(%rdi), %ymm13\nvmovdqu 448(%rdi), %ymm14\nvmovdqu 480(%rdi), %ymm15\n" \
            "ldmxcsr 632(%rdi)\n"                                                                          \
            "mov 512(%rdi), %rax\nmov 520(%rdi), %rbx\nmov 528(%rdi), %rcx\nmov 536(%rdi), %rdx\nmov 544(%rdi), %rsi\n"   \
            "mov 552(%rdi), %rbp\nmov 560(%rdi), %r8\nmov 568(%rdi), %r9\nmov 576(%rdi), %r10\nmov 584(%rdi), %r11\n"     \
            "mov 592(%rdi), %r12\nmov 600(%rdi), %r13\nmov 608(%rdi), %r14\nmov 616(%rdi), %r15\nmov 624(%rdi), %rdi\n"   \
            ".globl " #name "_at\n" #name "_at:\n" insn "\nud2\n");                                        \
    void name(const uint8_t *); extern char name##_at[]
#define SEGV_FORM(n, sfx)                                                                                  \
    SEGV_STUB(s_##n##sfx##_m, #n #sfx " (%rdx), %xmm1, %xmm0");                                            \
    SEGV_STUB(s_##n##sfx##_p, #n #sfx " (%rcx), %xmm1, %xmm0");                                            \
    SEGV_STUB(s_##n##sfx##_d, #n #sfx " (%rdx), %xmm0, %xmm1")
#define SEGV_DEF(n) SEGV_FORM(n, sd); SEGV_FORM(n, ss);
FORMS(SEGV_DEF)
// An unmasked invalid-operation exception from a signalling NaN source: the expansion runs its helper, which finds the
// exception pending, and the application gets SIGFPE at the instruction, with every register as before it.
#define FPE_FORM(n, sfx)                                                                                   \
    SEGV_STUB(f_##n##sfx##_r, #n #sfx " %xmm2, %xmm1, %xmm0");                                             \
    SEGV_STUB(f_##n##sfx##_m, #n #sfx " (%rdx), %xmm1, %xmm0")
#define FPE_DEF(n) FPE_FORM(n, sd); FPE_FORM(n, ss);
FORMS(FPE_DEF)
typedef struct { const char *name; void (*fn)(const uint8_t *); char *at; int base; } sform_t;   // base: rdx 0, rcx 1
#define SROW(n, sfx) {#n #sfx " m", s_##n##sfx##_m, s_##n##sfx##_m_at, 0}, {#n #sfx " p", s_##n##sfx##_p, s_##n##sfx##_p_at, 1}, \
                     {#n #sfx " d", s_##n##sfx##_d, s_##n##sfx##_d_at, 0},
#define SROWS(n) SROW(n, sd) SROW(n, ss)
static const sform_t sforms[] = {FORMS(SROWS)};
typedef struct { const char *name; void (*fn)(const uint8_t *); char *at; int dbl; } fform_t;
#define FROWS(n, sfx, d) {#n #sfx " r", f_##n##sfx##_r, f_##n##sfx##_r_at, d}, {#n #sfx " m", f_##n##sfx##_m, f_##n##sfx##_m_at, d},
#define FROWA(n) FROWS(n, sd, 1) FROWS(n, ss, 0)
static const fform_t fforms[] = {FORMS(FROWA)};
static volatile int seg_ok, seg_hit, want_sig = SIGSEGV;
static const char *seg_name;
static char *seg_at;
static uint8_t *seg_mem;
static void on_segv(int s, siginfo_t *si, void *u) {
    (void)s;
    ucontext_t *uc = u;
    greg_t *g = uc->uc_mcontext.gregs;
    static const int gi[] = {REG_RAX, REG_RBX, REG_RCX, REG_RDX, REG_RSI, REG_RBP, REG_R8, REG_R9, REG_R10, REG_R11,
                             REG_R12, REG_R13, REG_R14, REG_R15, REG_RDI};
    static const char *gn[] = {"rax", "rbx", "rcx", "rdx", "rsi", "rbp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rdi"};
    seg_hit++;
    seg_ok = 1;
    if (si->si_signo != want_sig || (want_sig == SIGSEGV && (uint8_t *)si->si_addr != seg_mem)) { printf("FAIL %s: si_addr %p, want %p\n", seg_name, si->si_addr, (void *)seg_mem); seg_ok = 0; }
    if ((char *)g[REG_RIP] != seg_at) { printf("FAIL %s: rip %llx, want %p\n", seg_name, (unsigned long long)g[REG_RIP], (void *)seg_at); seg_ok = 0; }
    for (int i = 0; i < 15; i++) {
        uint64_t want;
        memcpy(&want, spat + 512 + 8 * i, 8);
        if ((uint64_t)g[gi[i]] != want) { printf("FAIL %s: %s = %llx, want %llx\n", seg_name, gn[i], (unsigned long long)g[gi[i]], (unsigned long long)want); seg_ok = 0; }
    }
    char *fx = (char *)uc->uc_mcontext.fpregs;
    for (int y = 0; y < 16; y++) {
        if (memcmp(fx + 160 + 16 * y, spat + 32 * y, 16) != 0 || memcmp(fx + 576 + 16 * y, spat + 32 * y + 16, 16) != 0) {
            printf("FAIL %s: ymm%d changed\n", seg_name, y);
            seg_ok = 0;
        }
    }
    siglongjmp(jb, 1);
}
static int segv(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = on_segv;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigaction(SIGSEGV, &sa, NULL);
    seg_mem = page + 4096;   // the PROT_NONE page
    int fails = 0;
    for (size_t i = 0; i < sizeof sforms / sizeof sforms[0]; i++) {
        for (size_t k = 0; k < sizeof spat; k++) spat[k] = (uint8_t)(rnd() >> 7);
        // the register operands hold ordinary values; the pointer goes in rdx (slot 3) or rcx (slot 2)
        uint64_t v = (uint64_t)seg_mem;
        memcpy(spat + 512 + 8 * (sforms[i].base ? 2 : 3), &v, 8);
        uint32_t m0 = 0x1f80;
        memcpy(spat + 632, &m0, 4);
        seg_name = sforms[i].name;
        seg_at = sforms[i].at;
        seg_ok = 0;
        if (sigsetjmp(jb, 1) == 0) {
            sforms[i].fn(spat);
            printf("FAIL %s: no fault\n", sforms[i].name);
            return 1;
        }
        if (!seg_ok) fails++;
    }
    if (fails) { printf("FAIL segv: %d forms\n", fails); return 1; }
    printf("PASS segv %zu forms\n", sizeof sforms / sizeof sforms[0]);
    return 0;
}

static int fpe(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = on_segv;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigaction(SIGFPE, &sa, NULL);
    want_sig = SIGFPE;
    int fails = 0;
    for (size_t i = 0; i < sizeof fforms / sizeof fforms[0]; i++) {
        for (size_t k = 0; k < sizeof spat; k++) spat[k] = (uint8_t)(rnd() >> 7);
        uint64_t snan = fforms[i].dbl ? 0x7ff0000000000001ull : 0x7f800001ull;
        memcpy(spat + 64, &snan, 8);     // ymm2, element 0: the rm source
        memcpy(page, &snan, 8);          // and the memory source, in readable memory
        uint64_t v = (uint64_t)page;
        memcpy(spat + 512 + 8 * 3, &v, 8);
        uint32_t m0 = 0x1f00;            // invalid-operation exception unmasked
        memcpy(spat + 632, &m0, 4);
        seg_name = fforms[i].name;
        seg_at = fforms[i].at;
        seg_ok = 0;
        if (sigsetjmp(jb, 1) == 0) {
            fforms[i].fn(spat);
            __asm__ volatile("ldmxcsr %0" : : "m"(dflt_mxcsr));
            printf("FAIL %s: no SIGFPE\n", fforms[i].name);
            return 1;
        }
        __asm__ volatile("ldmxcsr %0" : : "m"(dflt_mxcsr));
        if (!seg_ok) fails++;
    }
    if (fails) { printf("FAIL fpe: %d forms\n", fails); return 1; }
    printf("PASS fpe %zu forms\n", sizeof fforms / sizeof fforms[0]);
    return 0;
}

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    page = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (page == MAP_FAILED || mprotect(page + 4096, 4096, PROT_NONE) != 0) return 2;
    for (size_t i = 0; i < sizeof pat; i++) pat[i] = (uint8_t)(i * 37 + 11);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = on_fpe;
    sa.sa_flags = SA_SIGINFO | SA_NODEFER;
    sigaction(SIGFPE, &sa, NULL);
    if (strcmp(argv[1], "segv") == 0) return segv();
    if (strcmp(argv[1], "fpe") == 0) return fpe();
    if (argc < 3) return 2;
    if (argc > 3) seed = strtoull(argv[3], NULL, 0);
    checking = strcmp(argv[1], "check") == 0;
    fp = fopen(argv[2], checking ? "rb" : "wb");
    if (fp == NULL) { perror("fopen"); return 2; }
    cases(cb_run);
    fclose(fp);
    if (bad_env || nbad) { printf("FAIL: %ld of %ld records differ%s\n", nbad, ncase, bad_env ? ", registers not preserved" : ""); return 1; }
    printf("PASS %s %ld cases\n", argv[1], ncase);
    return 0;
}
