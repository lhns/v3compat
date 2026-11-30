/* regstress THREADS SECONDS [jit] [sig] [xlsig] [idle] [badsig]: threads run hot shared code with every register at a
 * known value and check them all constantly, while other threads make DR flush, deliver signals or sit blocked. A wrong
 * register prints which and exits 77; badsig makes the handler flip a flag, which must be caught. sig sends SIGUSR1;
 * xlsig sends SIGSTKFLT, a signal DynamoRIO may not always delay, which it delivered at once from wherever the thread
 * was, inside an expansion too, until the fork held a kill-sent signal to the fragment's end like SIGUSR1. Interrupted
 * at an emulated instruction, every GPR must hold its value. kio has the kernel raise SIGXCPU in each worker (kio.h),
 * which DynamoRIO crashed on when it arrived in its own code. fmajit runs the scalar FMA sites (inline fast path and helper,
 * registers and memory sources) in mmap'd code, with every ymm and the GPRs the sites use checked by the signal handler wherever
 * the thread is interrupted, and the results by the code itself. */
#define _GNU_SOURCE
#include "kio.h"
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

__thread uint64_t exp_[16] __attribute__((aligned(32)));
__thread uint64_t yexp[4 * 14] __attribute__((aligned(32)));
__thread uint64_t got[16];
__thread uint64_t ygot[4 * 14] __attribute__((aligned(32)));
__thread uint64_t failk, iters, svrax, gotf, expf;
__thread uint64_t rexp[4 * 11] __attribute__((aligned(32)));
/* Scalar FMA sites: the destination's value before (fin14d for sd, fin14s for ss) and a memory source. */
__thread uint64_t fin14d[4] __attribute__((aligned(32))), fin14s[4] __attribute__((aligned(32)));
double fmemg = 3.0;
__thread int isworker;
__thread uint8_t sbuf[64], dbuf[64];
__thread uint8_t fstack[65536] __attribute__((aligned(16)));
volatile char stopf;
void chk(void);
void *chkp = (void *)chk;
void setf1(void); void setf0(void);
void *setf1p = (void *)setf1, *setf0p = (void *)setf0;
void run_blocks(void);
extern char blocks_start[], blocks_end[];
static const char *names[] = {"rax","rbx","rcx","rdx","rsi","rdi","rbp","r8","r9","r10","r11","r12","r13","r14","r15","rsp"};

void report(uint64_t ret) {
    char b[1024]; int n;
    long k = (long)failk;
    n = snprintf(b, sizeof b, "@@FAIL iter=%lu kind=%ld(%s) block_off=%ld\n", (unsigned long)iters, k,
                 k < 16 ? names[k] : k == 16 ? "CF" : k == 17 ? "flags" : k >= 100 ? "ymm" : "?", (long)(ret - (uint64_t)blocks_start));
    write(2, b, n);
    if (k == 17) { n = snprintf(b, sizeof b, "@@FLAGS exp=%03lx got=%03lx\n", (unsigned long)expf, (unsigned long)gotf); write(2, b, n); }
    if (k < 16) { n = snprintf(b, sizeof b, "@@ exp=%016lx got=%016lx\n", (unsigned long)exp_[k], (unsigned long)got[k]); write(2, b, n); }
    if (k >= 100) { int y = k - 100; n = snprintf(b, sizeof b, "@@ ymm%d exp=%016lx %016lx %016lx %016lx got=%016lx %016lx %016lx %016lx\n", y,
        (unsigned long)yexp[y*4],(unsigned long)yexp[y*4+1],(unsigned long)yexp[y*4+2],(unsigned long)yexp[y*4+3],
        (unsigned long)ygot[y*4],(unsigned long)ygot[y*4+1],(unsigned long)ygot[y*4+2],(unsigned long)ygot[y*4+3]); write(2, b, n); }
    for (int i = 0; i < 16; i++) { n = snprintf(b, sizeof b, "@@ %s=%016lx%s\n", names[i], (unsigned long)got[i], got[i]==exp_[i]?"":" WRONG"); write(2, b, n); }
    _exit(77);
}

#define CMPR(i, r) "cmp %fs:exp_@tpoff+8*" #i ", %" #r "\n jne fail" #i "\n"
/* AVX1 only, so the check itself runs natively under the client. */
#define CMPY(i) "vmovdqu %fs:yexp@tpoff+32*" #i ", %ymm15\n vxorps %ymm" #i ", %ymm15, %ymm15\n vptest %ymm15, %ymm15\n jnz faily" #i "\n"
/* An emulated instruction; its address goes to section exppc, where the handler checks every GPR. */
#define EXP(insn) "13: " insn "\n .pushsection exppc,\"a\"\n .quad 13b\n .popsection\n"
/* An expansion's result in ymm14 against the value worked out in plain C. */
#define CHK14(k) "vmovdqu %fs:rexp@tpoff+32*" #k ", %ymm15\n vxorps %ymm14, %ymm15, %ymm15\n vptest %ymm15, %ymm15\n jnz failx\n"
#define FAILR(i) "fail" #i ":\n movq $" #i ", %fs:failk@tpoff\n jmp fail\n"
#define FAILY(i) "faily" #i ":\n movq $100+" #i ", %fs:failk@tpoff\n jmp fail\n"
__asm__(
".text\n"
".globl chk\n chk:\n jnc failcf\n"
CMPR(0,rax) CMPR(1,rbx) CMPR(2,rcx) CMPR(3,rdx) CMPR(4,rsi) CMPR(5,rdi) CMPR(6,rbp) CMPR(7,r8) CMPR(8,r9)
CMPR(9,r10) CMPR(10,r11) CMPR(11,r12) CMPR(12,r13) CMPR(13,r14) CMPR(14,r15) CMPR(15,rsp)
CMPY(0) CMPY(1) CMPY(2) CMPY(3) CMPY(4) CMPY(5) CMPY(6) CMPY(7) CMPY(8) CMPY(9) CMPY(10) CMPY(11) CMPY(12) CMPY(13)
" ret\n"
"failx:\n movq $18, %fs:failk@tpoff\n jmp fail\n"
"setf1:\n pushq $0x8d7\n popfq\n ret\n"
"setf0:\n pushq $0x002\n popfq\n ret\n"
"failflags:\n movq $17, %fs:failk@tpoff\n mov %rax,%fs:gotf@tpoff\n mov %fs:svrax@tpoff,%rax\n jmp fail\n"
".macro CHECKF pat\n mov %rax,%fs:svrax@tpoff\n pushfq\n pop %rax\n and $0x8d5,%eax\n movq $\\pat,%fs:expf@tpoff\n cmp $\\pat,%eax\n jne failflags\n mov %fs:svrax@tpoff,%rax\n.endm\n"
"failcf:\n movq $16, %fs:failk@tpoff\n jmp fail\n"
FAILR(0) FAILR(1) FAILR(2) FAILR(3) FAILR(4) FAILR(5) FAILR(6) FAILR(7) FAILR(8) FAILR(9) FAILR(10) FAILR(11) FAILR(12) FAILR(13) FAILR(14) FAILR(15)
FAILY(0) FAILY(1) FAILY(2) FAILY(3) FAILY(4) FAILY(5) FAILY(6) FAILY(7) FAILY(8) FAILY(9) FAILY(10) FAILY(11) FAILY(12) FAILY(13)
"fail:\n"
" mov %rax,%fs:got@tpoff+0\n mov %rbx,%fs:got@tpoff+8\n mov %rcx,%fs:got@tpoff+16\n mov %rdx,%fs:got@tpoff+24\n"
" mov %rsi,%fs:got@tpoff+32\n mov %rdi,%fs:got@tpoff+40\n mov %rbp,%fs:got@tpoff+48\n mov %r8,%fs:got@tpoff+56\n"
" mov %r9,%fs:got@tpoff+64\n mov %r10,%fs:got@tpoff+72\n mov %r11,%fs:got@tpoff+80\n mov %r12,%fs:got@tpoff+88\n"
" mov %r13,%fs:got@tpoff+96\n mov %r14,%fs:got@tpoff+104\n mov %r15,%fs:got@tpoff+112\n mov %rsp,%fs:got@tpoff+120\n"
" vmovdqu %ymm0,%fs:ygot@tpoff\n vmovdqu %ymm1,%fs:ygot@tpoff+32\n vmovdqu %ymm2,%fs:ygot@tpoff+64\n vmovdqu %ymm3,%fs:ygot@tpoff+96\n"
" vmovdqu %ymm4,%fs:ygot@tpoff+128\n vmovdqu %ymm5,%fs:ygot@tpoff+160\n vmovdqu %ymm6,%fs:ygot@tpoff+192\n vmovdqu %ymm7,%fs:ygot@tpoff+224\n"
" vmovdqu %ymm8,%fs:ygot@tpoff+256\n vmovdqu %ymm9,%fs:ygot@tpoff+288\n vmovdqu %ymm10,%fs:ygot@tpoff+320\n vmovdqu %ymm11,%fs:ygot@tpoff+352\n"
" vmovdqu %ymm12,%fs:ygot@tpoff+384\n vmovdqu %ymm13,%fs:ygot@tpoff+416\n"
" mov (%rsp),%rdi\n mov %fs:0,%rax\n lea fstack@tpoff+65000(%rax),%rsp\n and $-16,%rsp\n call report\n"
".macro LOADG\n"
" mov %fs:exp_@tpoff+0,%rax\n mov %fs:exp_@tpoff+8,%rbx\n mov %fs:exp_@tpoff+16,%rcx\n mov %fs:exp_@tpoff+24,%rdx\n"
" mov %fs:exp_@tpoff+32,%rsi\n mov %fs:exp_@tpoff+40,%rdi\n mov %fs:exp_@tpoff+48,%rbp\n mov %fs:exp_@tpoff+56,%r8\n"
" mov %fs:exp_@tpoff+64,%r9\n mov %fs:exp_@tpoff+72,%r10\n mov %fs:exp_@tpoff+80,%r11\n mov %fs:exp_@tpoff+88,%r12\n"
" mov %fs:exp_@tpoff+96,%r13\n mov %fs:exp_@tpoff+104,%r14\n mov %fs:exp_@tpoff+112,%r15\n"
".endm\n"
".globl run_blocks\n run_blocks:\n push %rbx\n push %rbp\n push %r12\n push %r13\n push %r14\n push %r15\n"
" lea -8(%rsp),%rax\n mov %rax,%fs:exp_@tpoff+120\n"
" vmovdqu %fs:yexp@tpoff,%ymm0\n vmovdqu %fs:yexp@tpoff+32,%ymm1\n vmovdqu %fs:yexp@tpoff+64,%ymm2\n vmovdqu %fs:yexp@tpoff+96,%ymm3\n"
" vmovdqu %fs:yexp@tpoff+128,%ymm4\n vmovdqu %fs:yexp@tpoff+160,%ymm5\n vmovdqu %fs:yexp@tpoff+192,%ymm6\n vmovdqu %fs:yexp@tpoff+224,%ymm7\n"
" vmovdqu %fs:yexp@tpoff+256,%ymm8\n vmovdqu %fs:yexp@tpoff+288,%ymm9\n vmovdqu %fs:yexp@tpoff+320,%ymm10\n vmovdqu %fs:yexp@tpoff+352,%ymm11\n"
" vmovdqu %fs:yexp@tpoff+384,%ymm12\n vmovdqu %fs:yexp@tpoff+416,%ymm13\n"
" LOADG\n"
".globl blocks_start\nblocks_start:\n"
".rept 1500\n"
/* indirect jump through memory, call, direct */
" stc\n call chk\n jmp *1f(%rip)\n1: .quad 2f\n2:\n"
/* indirect call */
" stc\n call *chkp(%rip)\n jmp 3f\n nop\n3:\n"
/* rep movs */
" mov %fs:0,%rsi\n lea sbuf@tpoff(%rsi),%rsi\n mov %fs:0,%rdi\n lea dbuf@tpoff(%rdi),%rdi\n mov $64,%ecx\n rep movsb\n"
" mov %fs:exp_@tpoff+16,%rcx\n mov %fs:exp_@tpoff+32,%rsi\n mov %fs:exp_@tpoff+40,%rdi\n stc\n call chk\n jmp 4f\n4:\n"
/* loop, jrcxz, cmpxchg, flags live across a call */
" mov $3,%rcx\n5: loop 5b\n mov %fs:exp_@tpoff+16,%rcx\n jrcxz 7f\n"
" mov %rax,%rdx\n lock cmpxchg %rdx,%fs:iters@tpoff\n mov %fs:exp_@tpoff+0,%rax\n mov %fs:exp_@tpoff+24,%rdx\n"
" push %rax\n pop %rax\n stc\n call chk\n7:\n"
/* inline forms, then a helper form, each result checked */
EXP("vpaddq %ymm0, %ymm1, %ymm14") CHK14(0)
EXP("vpmuludq %ymm2, %ymm3, %ymm14") CHK14(1)
EXP("vpsllq $3, %ymm4, %ymm14") CHK14(2)
EXP("vpsrlq $1, %ymm5, %ymm14") CHK14(3)
EXP("vpaddd %ymm6, %ymm7, %ymm14") CHK14(4)
/* scalar FMA: sites that take the inline fast path (operands 3 and 5, PE set in MXCSR) and ones that take the helper
 * (a zero source), registers and memory (rip-relative, and below rsp); ymm14 holds the destination, with other bits */
" vmovdqu %fs:fin14d@tpoff, %ymm14\n"
EXP("vfmadd231sd %xmm8, %xmm9, %xmm14") CHK14(5)
" vmovdqu %fs:fin14d@tpoff, %ymm14\n"
EXP("vfmadd213sd %xmm10, %xmm8, %xmm14") CHK14(6)
" vmovdqu %fs:fin14s@tpoff, %ymm14\n"
EXP("vfnmadd231ss %xmm11, %xmm12, %xmm14") CHK14(7)
" vmovdqu %fs:fin14s@tpoff, %ymm14\n"
EXP("vfmsub132ss %xmm13, %xmm12, %xmm14") CHK14(8)
" vmovdqu %fs:fin14d@tpoff, %ymm14\n"
EXP("vfmadd231sd fmemg(%rip), %xmm9, %xmm14") CHK14(5)
" vmovdqu %fs:fin14s@tpoff, %ymm14\n vmovss %xmm11, -64(%rsp)\n"
EXP("vfmadd231ss -64(%rsp), %xmm12, %xmm14") CHK14(10)
/* all arithmetic flags live across ret, indirect jump and indirect call */
" call setf1\n CHECKF 0x8d5\n call setf0\n CHECKF 0x000\n"
" pushq $0x8d7\n popfq\n jmp *6f(%rip)\n6: .quad 9f\n9:\n CHECKF 0x8d5\n"
" pushq $0x002\n popfq\n jmp *11f(%rip)\n11: .quad 12f\n12:\n CHECKF 0x000\n"
" call *setf1p(%rip)\n CHECKF 0x8d5\n call *setf0p(%rip)\n CHECKF 0x000\n"
".endr\n"
".globl blocks_end\nblocks_end:\n"
" incq %fs:iters@tpoff\n cmpb $0,stopf(%rip)\n jne 8f\n jmp blocks_start\n"
"8: vzeroupper\n pop %r15\n pop %r14\n pop %r13\n pop %r12\n pop %rbp\n pop %rbx\n ret\n");

static uint64_t total;
static int kio;

/* ---- fmajit: scalar FMA sites in mmap'd code. The template is position independent (rdi = a jctx); a copy of it runs
 * from fresh mappings, so its blocks have no module to re-decode and DynamoRIO keeps their translations. ymm0..13 and 15
 * and rcx rdx rsi r8..r11 never change while it runs, except in the sites' own expansions, which the handler checks. */
typedef struct {
    uint8_t y[16][32];       /* 0: ymm0..15 */
    uint8_t fd[32], fs[32];  /* 512, 544: ymm14 before an sd, an ss site */
    uint8_t ex[8][32];       /* 576: ymm14 expected after each site */
    uint64_t g[8];           /* 832: rcx rdx rsi r8 r9 r10 r11 */
    double memd;             /* 896 */
    float memf;              /* 904 */
    uint32_t pad0;
    uint32_t fail;           /* 912: the failing site's expected-value offset */
    uint8_t pad[44];
    uint8_t out[16][32];     /* 960: ymm0..15 at the end */
} jctx;
#define JSITE(fin, ex, insn) " vmovdqu " #fin "(%rdi), %ymm14\n " insn "\n vxorps " #ex "(%rdi), %ymm14, %ymm14\n" \
    " vptest %ymm14, %ymm14\n jz 1f\n movl $" #ex ", 912(%rdi)\n ret\n1:\n"
__asm__(".text\n.globl fma_tmpl_start\nfma_tmpl_start:\n"
" vmovdqu 0(%rdi), %ymm0\n vmovdqu 32(%rdi), %ymm1\n vmovdqu 64(%rdi), %ymm2\n vmovdqu 96(%rdi), %ymm3\n"
" vmovdqu 128(%rdi), %ymm4\n vmovdqu 160(%rdi), %ymm5\n vmovdqu 192(%rdi), %ymm6\n vmovdqu 224(%rdi), %ymm7\n"
" vmovdqu 256(%rdi), %ymm8\n vmovdqu 288(%rdi), %ymm9\n vmovdqu 320(%rdi), %ymm10\n vmovdqu 352(%rdi), %ymm11\n"
" vmovdqu 384(%rdi), %ymm12\n vmovdqu 416(%rdi), %ymm13\n vmovdqu 480(%rdi), %ymm15\n"
" mov 832(%rdi), %rcx\n mov 840(%rdi), %rdx\n mov 848(%rdi), %rsi\n mov 856(%rdi), %r8\n mov 864(%rdi), %r9\n"
" mov 872(%rdi), %r10\n mov 880(%rdi), %r11\n"
".globl fma_tmpl_body\nfma_tmpl_body:\n"
".rept 40\n"
JSITE(512, 576, "vfmadd231sd %xmm8, %xmm9, %xmm14")
JSITE(512, 608, "vfmadd213sd %xmm10, %xmm8, %xmm14")
JSITE(544, 640, "vfnmadd231ss %xmm11, %xmm12, %xmm14")
JSITE(544, 672, "vfmsub132ss %xmm13, %xmm12, %xmm14")
JSITE(512, 704, "vfnmsub213sd 896(%rdi), %xmm9, %xmm14")
JSITE(512, 736, "vfmsub231sd (%rcx), %xmm9, %xmm14")
JSITE(544, 768, "vfnmadd132ss (%rdx), %xmm12, %xmm14")
" vmovss %xmm11, -64(%rsp)\n"
JSITE(544, 800, "vfmadd132ss -64(%rsp), %xmm12, %xmm14")
".endr\n"
".globl fma_tmpl_epi\nfma_tmpl_epi:\n"
" vmovdqu %ymm0, 960(%rdi)\n vmovdqu %ymm1, 992(%rdi)\n vmovdqu %ymm2, 1024(%rdi)\n vmovdqu %ymm3, 1056(%rdi)\n"
" vmovdqu %ymm4, 1088(%rdi)\n vmovdqu %ymm5, 1120(%rdi)\n vmovdqu %ymm6, 1152(%rdi)\n vmovdqu %ymm7, 1184(%rdi)\n"
" vmovdqu %ymm8, 1216(%rdi)\n vmovdqu %ymm9, 1248(%rdi)\n vmovdqu %ymm10, 1280(%rdi)\n vmovdqu %ymm11, 1312(%rdi)\n"
" vmovdqu %ymm12, 1344(%rdi)\n vmovdqu %ymm13, 1376(%rdi)\n vmovdqu %ymm15, 1440(%rdi)\n"
" ret\n.globl fma_tmpl_end\nfma_tmpl_end:\n");
extern char fma_tmpl_start[], fma_tmpl_body[], fma_tmpl_epi[], fma_tmpl_end[];
__thread uint64_t jlo, jhi, jctxp;
__thread uint8_t jy[16 * 32], jgv[8 * 8];

static void *fmajit(void *arg) {
    uint64_t base = 0x1111000000000000ull * ((uint64_t)((long)arg) + 1);
    size_t tl = (size_t)(fma_tmpl_end - fma_tmpl_start);
    jctx *c = aligned_alloc(32, sizeof(jctx));
    memset(c, 0, sizeof *c);
    for (int i = 0; i < 16 * 4; i++) ((uint64_t *)c->y)[i] = base ^ (0x0202020202ull * (i + 1));
    double d3 = 3.0, d5 = 5.0, d2 = 2.0, d0 = 0.0;
    float f3 = 3.0f, f5 = 5.0f, f2 = 2.0f, f0 = 0.0f;
    uint64_t *y = (uint64_t *)c->y;
    memcpy(&y[8 * 4], &d3, 8); memcpy(&y[9 * 4], &d5, 8); memcpy(&y[10 * 4], &d0, 8);
    memcpy(&y[11 * 4], &f3, 4); y[11 * 4] |= 0x7f800001ull << 32;
    memcpy(&y[12 * 4], &f5, 4); y[12 * 4] |= 1ull << 32;
    memcpy(&y[13 * 4], &f0, 4); y[13 * 4] |= 0x7f800001ull << 32;
    uint64_t *fd = (uint64_t *)c->fd, *fs = (uint64_t *)c->fs;
    memcpy(&fd[0], &d2, 8); fd[1] = 0x7ff0000000000001ull; fd[2] = 0x7ff8000000000001ull; fd[3] = base;
    fs[0] = 0x3f800000ull << 32; memcpy(&fs[0], &f2, 4); fs[1] = 0x7ff0000000000001ull; fs[2] = 1; fs[3] = base;
    c->memd = 3.0; c->memf = 3.0f;
    c->g[0] = (uint64_t)&c->memd; c->g[1] = (uint64_t)&c->memf;
    for (int i = 2; i < 7; i++) c->g[i] = base + 0x0101010101ull * (i + 1);
    double e[8] = {17.0, 6.0, 0, 0, -13.0, 13.0, 0, 0};
    float g[8] = {0, 0, -13.0f, -5.0f, 0, 0, -1.0f, 11.0f};
    for (int k = 0; k < 8; k++) {
        uint64_t *x = (uint64_t *)c->ex[k];
        int sd = k < 2 || (k >= 4 && k < 6);
        x[1] = sd ? fd[1] : fs[1];
        if (sd) memcpy(&x[0], &e[k], 8);
        else { x[0] = fs[0] & ~0xffffffffull; uint32_t u; memcpy(&u, &g[k], 4); x[0] |= u; }
    }
    memcpy(jy, c->y, sizeof jy);
    for (int i = 0; i < 7; i++) memcpy(jgv + 8 * i, &c->g[i], 8);
    jctxp = (uint64_t)c;
    isworker = 1;
    { uint32_t m = 0x1fa0; __asm__ volatile("ldmxcsr %0" : : "m"(m)); }
    if (kio && kio_add()) _exit(83);
    unsigned char *code = NULL;
    for (uint64_t it = 0; !stopf; it++) {
        if (it % 64 == 0) {   /* fresh code: a new mapping, the old one gone */
            if (code) { jlo = jhi = 0; munmap(code, 65536); }
            code = mmap(0, 65536, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
            if (code == MAP_FAILED) _exit(78);
            memcpy(code, fma_tmpl_start, tl);
            jlo = (uint64_t)code + (fma_tmpl_body - fma_tmpl_start);
            jhi = (uint64_t)code + (fma_tmpl_epi - fma_tmpl_start);
        }
        c->fail = 0;
        ((void (*)(jctx *))code)(c);
        iters++;
        if (c->fail || memcmp(c->out, c->y, 14 * 32) != 0 || memcmp(c->out[15], c->y[15], 32) != 0) {
            char b[200];
            int n = snprintf(b, sizeof b, "@@FAIL fmajit iter=%lu site=%u regs %s\n", (unsigned long)it, c->fail,
                             c->fail ? "" : "changed at the end");
            write(2, b, n);
            _exit(84);
        }
    }
    jlo = jhi = 0;
    __atomic_add_fetch(&total, iters, __ATOMIC_RELAXED);
    return NULL;
}
static void *worker(void *arg) {
    uint64_t base = 0x1111000000000000ull * (uint64_t)((long)arg + 1);
    for (int i = 0; i < 15; i++) exp_[i] = base + 0x0101010101ull * (i + 1);
    for (int i = 0; i < 56; i++) yexp[i] = base ^ (0x0202020202ull * (i + 1));
    for (int l = 0; l < 4; l++) {
        rexp[0 * 4 + l] = yexp[1 * 4 + l] + yexp[0 * 4 + l];
        rexp[1 * 4 + l] = (yexp[3 * 4 + l] & 0xffffffffu) * (yexp[2 * 4 + l] & 0xffffffffu);
        rexp[2 * 4 + l] = yexp[4 * 4 + l] << 3;
        rexp[3 * 4 + l] = yexp[5 * 4 + l] >> 1;
        uint32_t a = (uint32_t)yexp[6 * 4 + l], b = (uint32_t)(yexp[6 * 4 + l] >> 32), c = (uint32_t)yexp[7 * 4 + l], d = (uint32_t)(yexp[7 * 4 + l] >> 32);
        rexp[4 * 4 + l] = (uint64_t)(uint32_t)(a + c) | ((uint64_t)(uint32_t)(b + d) << 32);
    }
    /* ymm8..13 hold the FMA sites' operands (element 0; the rest of each stays junk, SNaNs included). */
    static const float f3 = 3.0f, f5 = 5.0f, f0 = 0.0f, f2 = 2.0f, f17 = 17.0f, f13 = -13.0f, f_5 = -5.0f;
    double d3 = 3.0, d5 = 5.0, d2 = 2.0, d17 = 17.0, d6 = 6.0;
    uint32_t u3, u5, u0, u2, u17, u13, u5n;
    memcpy(&u3, &f3, 4); memcpy(&u5, &f5, 4); memcpy(&u0, &f0, 4); memcpy(&u2, &f2, 4); memcpy(&u17, &f17, 4);
    memcpy(&u13, &f13, 4); memcpy(&u5n, &f_5, 4);
    memcpy(&yexp[8 * 4], &d3, 8); memcpy(&yexp[9 * 4], &d5, 8); yexp[10 * 4] = 0;
    yexp[11 * 4] = 0x7f800001ull << 32 | u3; yexp[12 * 4] = 1ull << 32 | u5; yexp[13 * 4] = 0x7f800001ull << 32 | u0;
    memcpy(&fin14d[0], &d2, 8); fin14d[1] = 0x7ff0000000000001ull; fin14d[2] = 0x7ff8000000000001ull; fin14d[3] = base;
    fin14s[0] = 0x3f800000ull << 32 | u2; fin14s[1] = 0x7ff0000000000001ull; fin14s[2] = 1; fin14s[3] = base;
    memcpy(&rexp[5 * 4], &d17, 8); rexp[5 * 4 + 1] = fin14d[1];
    memcpy(&rexp[6 * 4], &d6, 8); rexp[6 * 4 + 1] = fin14d[1];
    rexp[7 * 4] = (fin14s[0] & ~0xffffffffull) | u13; rexp[7 * 4 + 1] = fin14s[1];
    rexp[8 * 4] = (fin14s[0] & ~0xffffffffull) | u5n; rexp[8 * 4 + 1] = fin14s[1];
    { uint32_t x; memcpy(&x, &f17, 4); rexp[10 * 4] = (fin14s[0] & ~0xffffffffull) | x; rexp[10 * 4 + 1] = fin14s[1]; }
    { uint32_t m = 0x1fa0; __asm__ volatile("ldmxcsr %0" : : "m"(m)); }   /* PE set: the inline FMA path's condition */
    isworker = 1;
    if (kio && kio_add()) _exit(83);
    run_blocks();
    __atomic_add_fetch(&total, iters, __ATOMIC_RELAXED);
    return NULL;
}
static uint64_t jits;
static void *jitter(void *arg) {
    (void)arg;
    for (uint32_t v = 1; !stopf; v++) {
        unsigned char *p = mmap(0, 8192, PROT_READ|PROT_WRITE|PROT_EXEC, MAP_PRIVATE|MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) _exit(78);
        for (int k = 0; k < 40; k++) {             /* unique code, each hot enough to become a trace */
            unsigned char *q = p + k * 16;
            q[0] = 0xb8; memcpy(q + 1, &v, 4); q[5] = 0xc3;
            uint32_t (*f)(void) = (uint32_t (*)(void))q;
            for (int r = 0; r < 60; r++) if (f() != v) { write(2, "@@JITWRONG\n", 11); _exit(79); }
        }
        munmap(p, 8192);
        jits++;
    }
    return NULL;
}
#include <ucontext.h>
static int badsig;
static uint64_t nsig, nsigblk, nsigexp;
extern const uint64_t __start_exppc[], __stop_exppc[];
/* The emulated instructions' addresses, in order. */
static int at_exp(uint64_t pc) {
    long lo = 0, hi = __stop_exppc - __start_exppc - 1;
    while (lo <= hi) {
        long m = (lo + hi) / 2;
        if (__start_exppc[m] == pc) return 1;
        if (__start_exppc[m] < pc) lo = m + 1; else hi = m - 1;
    }
    return 0;
}
static void onsig(int s, siginfo_t *si, void *u) {
    (void)s; (void)si;
    ucontext_t *uc = (ucontext_t *)u;
    greg_t *g = uc->uc_mcontext.gregs;
    __atomic_add_fetch(&nsig, 1, __ATOMIC_RELAXED);
    if (badsig) g[REG_EFL] ^= 0x40;
    uint64_t pc = (uint64_t)g[REG_RIP];
    if (isworker && jlo && pc >= jlo && pc < jhi) {
        /* fmajit: the sites never change these, so they hold their values at whatever pc the thread is stopped at. */
        static const int ji[] = {REG_RCX, REG_RDX, REG_RSI, REG_R8, REG_R9, REG_R10, REG_R11};
        char b[200]; int n;
        __atomic_add_fetch(&nsigblk, 1, __ATOMIC_RELAXED);
        for (int i = 0; i < 7; i++) {
            uint64_t want; memcpy(&want, jgv + 8 * i, 8);
            if ((uint64_t)g[ji[i]] != want) {
                n = snprintf(b, sizeof b, "@@FAIL fmajit handler gpr %d exp=%016lx got=%016lx pc_off=%ld\n", i, (unsigned long)want, (unsigned long)g[ji[i]], (long)(pc - jlo));
                write(2, b, n); _exit(85);
            }
        }
        if ((uint64_t)g[REG_RDI] != jctxp) { write(2, "@@FAIL fmajit handler rdi\n", 26); _exit(85); }
        char *fq = (char *)uc->uc_mcontext.fpregs;
        for (int y = 0; y < 16; y++) {
            if (y == 14) continue;
            if (memcmp(fq + 160 + 16 * y, jy + 32 * y, 16) != 0 || memcmp(fq + 576 + 16 * y, jy + 32 * y + 16, 16) != 0) {
                n = snprintf(b, sizeof b, "@@FAIL fmajit handler ymm%d changed pc_off=%ld\n", y, (long)(pc - jlo));
                write(2, b, n); _exit(81);
            }
        }
    }
    if (isworker && pc >= (uint64_t)blocks_start && pc < (uint64_t)blocks_end) {
        /* Registers the blocks never change must be right in what the handler sees, wherever it interrupted. */
        static const int gi[] = {REG_RBX, REG_RBP, REG_R8, REG_R9, REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15};
        static const int ei[] = {1, 6, 7, 8, 9, 10, 11, 12, 13, 14};
        char b[200]; int n;
        __atomic_add_fetch(&nsigblk, 1, __ATOMIC_RELAXED);
        for (int i = 0; i < 10; i++)
            if ((uint64_t)g[gi[i]] != exp_[ei[i]]) {
                n = snprintf(b, sizeof b, "@@FAIL handler gpr %s exp=%016lx got=%016lx pc_off=%ld\n", names[ei[i]], (unsigned long)exp_[ei[i]], (unsigned long)g[gi[i]], (long)(pc - (uint64_t)blocks_start));
                write(2, b, n); _exit(80);
            }
        if (at_exp(pc)) {
            /* Interrupted in or right before an expansion: every GPR holds its loaded value there. */
            static const int ga[] = {REG_RAX, REG_RBX, REG_RCX, REG_RDX, REG_RSI, REG_RDI, REG_RBP, REG_R8, REG_R9,
                                     REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15, REG_RSP};
            __atomic_add_fetch(&nsigexp, 1, __ATOMIC_RELAXED);
            for (int i = 0; i < 16; i++)
                if ((uint64_t)g[ga[i]] != exp_[i] + (i == 15 ? 8 : 0)) {   /* exp_ holds rsp as chk sees it */
                    n = snprintf(b, sizeof b, "@@FAIL handler at an expansion: %s exp=%016lx got=%016lx pc_off=%ld\n", names[i], (unsigned long)exp_[i], (unsigned long)g[ga[i]], (long)(pc - (uint64_t)blocks_start));
                    write(2, b, n); _exit(82);
                }
        }
        char *fp = (char *)uc->uc_mcontext.fpregs;
        for (int y = 0; y < 14; y++) {
            uint64_t lo[2], hi[2];
            memcpy(lo, fp + 160 + 16 * y, 16); memcpy(hi, fp + 576 + 16 * y, 16);
            if (lo[0] != yexp[y*4] || lo[1] != yexp[y*4+1] || hi[0] != yexp[y*4+2] || hi[1] != yexp[y*4+3]) {
                n = snprintf(b, sizeof b, "@@FAIL handler ymm%d got=%016lx %016lx %016lx %016lx pc_off=%ld\n", y, (unsigned long)lo[0], (unsigned long)lo[1], (unsigned long)hi[0], (unsigned long)hi[1], (long)(pc - (uint64_t)blocks_start));
                write(2, b, n); _exit(81);
            }
        }
    }
    /* Run an inline expansion in the handler and leave every vector register changed: sigreturn must restore them. */
    __asm__ volatile("vpaddq %%ymm0, %%ymm1, %%ymm14\n vzeroall\n" : : : "xmm0","xmm1","xmm2","xmm3","xmm4","xmm5","xmm6","xmm7","xmm8","xmm9","xmm10","xmm11","xmm12","xmm13","xmm14","xmm15");
}
static void *idler(void *arg) { (void)arg; for (;;) pause(); return NULL; }
int main(int c, char **v) {
    int n = atoi(v[1]), secs = atoi(v[2]), jit = 0, sg = 0, idle = 0, fj = 0, signo = SIGUSR1;
    for (int i = 3; i < c; i++) { if (!strcmp(v[i], "jit")) jit = 1; if (!strcmp(v[i], "sig")) sg = 1; if (!strcmp(v[i], "xlsig")) { sg = 1; signo = SIGSTKFLT; } if (!strcmp(v[i], "idle")) idle = 1; if (!strcmp(v[i], "kio")) kio = 1; if (!strcmp(v[i], "fmajit")) fj = 1; if (!strcmp(v[i], "badsig")) { badsig = 1; sg = 1; } }
    pthread_t t[64], j, d;
    struct sigaction sa; memset(&sa, 0, sizeof sa); sa.sa_sigaction = onsig; sa.sa_flags = SA_SIGINFO | SA_RESTART; sigaction(SIGUSR1, &sa, 0); sigaction(SIGXCPU, &sa, 0); sigaction(SIGSTKFLT, &sa, 0);
    for (long i = 0; i < n; i++) pthread_create(&t[i], 0, fj ? fmajit : worker, (void *)i);
    if (jit) pthread_create(&j, 0, jitter, 0);
    if (idle) pthread_create(&d, 0, idler, 0);
    if (kio && kio_start()) _exit(83);
    for (int ms = 0; ms < secs * 100; ms++) {
        if (!sg) { usleep(10000); continue; }
        for (int k = 0; k < 20; k++) { usleep(400); for (int i = 0; i < n; i++) pthread_kill(t[i], signo); }
    }
    stopf = 1;
    kio_stop = 1;
    for (int i = 0; i < n; i++) pthread_join(t[i], 0);
    if (jit) pthread_join(j, 0);
    printf("ok sig=%lu inblocks=%lu atexp=%lu iters=%lu jits=%lu\n", (unsigned long)nsig, (unsigned long)nsigblk, (unsigned long)nsigexp, (unsigned long)total, (unsigned long)jits);
    return 0;
}
