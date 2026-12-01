/* group_end cap ms pre|post KIND [vfork]: test/thread_exit.c where one app thread dies of KIND while threads start
 * and end: pre at ms/2, post 1 ms after main's go (main then _exits with 3). KIND: segv (read of address 16), abrt
 * (abort()), bus (read past the end of a truncated memfd mapping), ill (ud2), fpe (integer divide by zero), ksegv
 * (raise(SIGSEGV)). With vfork a thread keeps a vfork child alive meanwhile (each spins 20 ms, then exits). Natively
 * pre ends with that signal's status (139, 134, 135, 132, 136, 139) and post with 3. TE_STAMP=1 prints when main exits
 * and when the fault comes. With pre main waits 10 s, not ms. test/vfork_group_end.sh runs it. */
#define _GNU_SOURCE
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdint.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <sys/wait.h>
#include <unistd.h>

static int cap;
static volatile int live, created, failed;
static pthread_attr_t detached;
static void *worker(void *arg);

static int start(void *arg) {
    pthread_t t;
    int ok = 0;
    if (__atomic_add_fetch(&live, 1, __ATOMIC_RELAXED) <= cap) {
        ok = pthread_create(&t, &detached, worker, arg) == 0;
        __atomic_add_fetch(ok ? &created : &failed, 1, __ATOMIC_RELAXED);
    }
    if (!ok) __atomic_sub_fetch(&live, 1, __ATOMIC_RELAXED);
    return ok;
}

static void *worker(void *arg) {
    volatile int sink = 0;
    for (int i = 0; i < 200; i++) sink += i;
    if (arg) start(0);
    __atomic_sub_fetch(&live, 1, __ATOMIC_RELAXED);
    return 0;
}

static volatile int go, zero;
static const char *kind = "segv";
static volatile char *busmap;
static long ms;
static int pre;

static void stamp(const char *what);
/* TE_STAMP: "@@W who r errno" when a sleep returns early (lab). */
static void wake(const char *who, int r) {
    if (r == 0 || !getenv("TE_STAMP")) return;
    char b[96];
    int e = errno, n = snprintf(b, sizeof b, "@@W %s r=%d errno=%d\n", who, r, e);
    if (write(2, b, n) < 0) return;
    stamp(who);
}

static void *faulter(void *arg) {
    (void)arg;
    stamp("start");
    if (pre) {
        struct timespec h = {ms / 2000, (ms % 2000) * 500000L};
        wake("faulter", nanosleep(&h, 0));
    } else {
        /* TE_POSTMS (1) ms after main's go: natively exit_group has ended us by then. */
        while (!go) sched_yield();
        const char *pm = getenv("TE_POSTMS");
        long d = pm ? atol(pm) : 1;
        struct timespec h = {d / 1000, (d % 1000) * 1000000L};
        nanosleep(&h, 0);
    }
    stamp("fault");
    if (!strcmp(kind, "abrt")) abort();
    if (!strcmp(kind, "bus")) return (void *)(long)busmap[0];
    if (!strcmp(kind, "ill")) __builtin_trap();
    if (!strcmp(kind, "fpe")) {
        int q, z = zero; /* idiv itself: gcc turns 1 / x into a compare */
        __asm__ volatile("cltd; idivl %2" : "=a"(q) : "a"(7), "r"(z) : "edx");
        return (void *)(long)q;
    }
    if (!strcmp(kind, "ksegv")) raise(SIGSEGV);
    return (void *)(long)*(volatile int *)16;
}

/* TE_STAMP=1: "@@T what ns" on stderr, CLOCK_MONOTONIC, with no lock (raw write). */
static void stamp(const char *what) {
    if (!getenv("TE_STAMP")) return;
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    char b[64];
    int n = snprintf(b, sizeof b, "@@T %s %ld\n", what, t.tv_sec * 1000000000L + t.tv_nsec);
    if (write(2, b, n) < 0) return;
}

/* Keeps a vfork child alive most of the time: each spins 20 ms in the child. */
static void *vforker(void *arg) {
    (void)arg;
    for (;;) {
        pid_t c = vfork();
        if (c == 0) {
            struct timespec t0, t;
            clock_gettime(CLOCK_MONOTONIC, &t0);
            do clock_gettime(CLOCK_MONOTONIC, &t);
            while ((t.tv_sec - t0.tv_sec) * 1000000000L + t.tv_nsec - t0.tv_nsec < 20000000L);
            _exit(0);
        }
        if (c > 0) waitpid(c, 0, 0);
    }
}

/* vfork0: the same with a vfork-like clone3 whose child sends no SIGCHLD, waited for with __WALL. */
static void spin_exit(void) {
    struct timespec t0, t;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    do clock_gettime(CLOCK_MONOTONIC, &t);
    while ((t.tv_sec - t0.tv_sec) * 1000000000L + t.tv_nsec - t0.tv_nsec < 20000000L);
    syscall(SYS_exit, 0);
    for (;;) ;
}
static void *vforker0(void *arg) {
    (void)arg;
    static char stack[65536] __attribute__((aligned(16)));
    struct { uint64_t flags, pidfd, child_tid, parent_tid, exit_signal, stack, stack_size, tls; } ca;
    for (;;) {
        long r;
        register long r8 __asm__("r8") = (long)spin_exit;
        memset(&ca, 0, sizeof ca);
        ca.flags = 0x100 | 0x4000; /* CLONE_VM | CLONE_VFORK */
        ca.stack = (uint64_t)stack;
        ca.stack_size = sizeof stack;
        __asm__ volatile("syscall\n test %%rax,%%rax\n jnz 1f\n call *%%r8\n 1:\n"
                         : "=a"(r) : "0"(SYS_clone3), "D"(&ca), "S"(sizeof ca), "r"(r8) : "rcx", "r11", "rdx", "memory");
        if (r > 0) waitpid((pid_t)r, 0, __WALL);
    }
}

static void *spawner(void *arg) {
    (void)arg;
    for (;;)
        if (!start((void *)1)) sched_yield();
}

int main(int argc, char **argv) {
    pthread_t t;
    cap = argc > 1 ? atoi(argv[1]) : 64;
    ms = argc > 2 ? atoi(argv[2]) : 300;
    pre = argc > 3 && !strcmp(argv[3], "pre");
    if (argc > 4) kind = argv[4];
    int with_vfork = argc > 5 && !strcmp(argv[5], "vfork"), with_vfork0 = argc > 5 && !strcmp(argv[5], "vfork0");
    stamp("main");
    /* pre: main outlives the fault by far, so only the fault can end the process. */
    long wait_ms = pre ? 10000 : ms;
    struct timespec d = {wait_ms / 1000, (wait_ms % 1000) * 1000000L};
    int fd = memfd_create("te_sig", 0);
    if (fd < 0 || ftruncate(fd, 4096)) return 2;
    busmap = mmap(0, 4096, PROT_READ, MAP_SHARED, fd, 0);
    if (busmap == MAP_FAILED || ftruncate(fd, 0)) return 2;
    if (pthread_attr_init(&detached) || pthread_attr_setdetachstate(&detached, PTHREAD_CREATE_DETACHED)) return 2;
    if (with_vfork && pthread_create(&t, &detached, vforker, 0)) return 2;
    if (with_vfork0 && pthread_create(&t, &detached, vforker0, 0)) return 2;
    for (int i = 0; i < 4; i++)
        if (pthread_create(&t, 0, spawner, 0)) return 2;
    if (pthread_create(&t, &detached, faulter, 0)) return 2;
    wake("main", nanosleep(&d, 0));
    printf("created %d, failed %d\n", created, failed);
    fflush(stdout);
    go = 1;
    stamp("exit");
    _exit(3);
}
