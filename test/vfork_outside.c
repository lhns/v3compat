/* vfork_outside SIG child|group dfl|handler [storm]: while vfork children keep starting (each runs a few syscalls, then
 * execs /bin/true), another process (in its own process group) sends one SIG (TERM, INT or KILL) at a random point of a
 * child's life: to that child, or to our process group, as Ctrl-C, a service stop or a pod's grace-period expiry would.
 * With handler we catch TERM and INT (a vfork child shares the handler and runs it). Natively: to a child, we go on and
 * print PASS (status 0); to the group, dfl ends us with 128 + SIG, handler goes on to PASS, KILL ends us with 137. Run it
 * as a process group leader (setsid). With storm, 200 such signals 1 ms apart, and the children set TERM and INT back
 * to their default first, as posix_spawn's do (lab/jspawn.sh's storm). */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define F_VM 0x100ull
#define F_VFORK 0x4000ull
#define F_PARENT_SETTID 0x100000ull

struct args { uint64_t flags, pidfd, child_tid, parent_tid, exit_signal, stack, stack_size, tls; };

static struct { volatile int child_tid, done, sent; } *sh;
static char *const targv[] = {"true", 0};
static char *const tenv[] = {0};
static volatile int handled;
static void on_sig(int s) { (void)s; handled++; }

static long sc4(long n, long a, long b, long c, long d) {
    register long r10 __asm__("r10") = d;
    long r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory");
    return r;
}

/* Raw syscalls only, as it shares our memory. */
static int storm;
static __attribute__((noreturn)) void child(void) {
    long r;
    if (storm) {
        /* As posix_spawn's child does: the parent's handled signals back to their default. */
        struct { void *h; unsigned long flags; void *restorer; unsigned long mask; } dfl = {0};
        sc4(SYS_rt_sigaction, SIGTERM, (long)&dfl, 0, 8);
        sc4(SYS_rt_sigaction, SIGINT, (long)&dfl, 0, 8);
    }
    for (int j = 0; j < 20; j++) {
        unsigned long cur;
        sc4(SYS_rt_sigprocmask, SIG_BLOCK, 0, (long)&cur, 8);
        sc4(SYS_getpid, 0, 0, 0, 0);
    }
    __asm__ volatile("syscall" : "=a"(r) : "a"(SYS_execve), "D"("/bin/true"), "S"(targv), "d"(tenv) : "rcx", "r11", "memory");
    __asm__ volatile("syscall" : : "a"(SYS_exit_group), "D"(127) : "rcx", "r11", "memory");
    __builtin_unreachable();
}

static pid_t clone3_vfork(void) {
    static char stack[65536] __attribute__((aligned(16)));
    struct args ca;
    long r;
    register long r8 __asm__("r8") = (long)child;
    memset(&ca, 0, sizeof ca);
    ca.flags = F_VM | F_VFORK | F_PARENT_SETTID;
    ca.parent_tid = (uint64_t)&sh->child_tid;
    ca.exit_signal = SIGCHLD;
    ca.stack = (uint64_t)stack;
    ca.stack_size = sizeof stack;
    __asm__ volatile("syscall\n test %%rax,%%rax\n jnz 1f\n call *%%r8\n 1:\n"
                     : "=a"(r) : "0"(SYS_clone3), "D"(&ca), "S"(sizeof ca), "r"(r8) : "rcx", "r11", "rdx", "memory");
    return r < 0 ? (errno = (int)-r, -1) : (pid_t)r;
}

int main(int argc, char **argv) {
    if (argc < 4) return 2;
    int sig = !strcmp(argv[1], "TERM") ? SIGTERM : !strcmp(argv[1], "INT") ? SIGINT : SIGKILL;
    int group = !strcmp(argv[2], "group"), handler = !strcmp(argv[3], "handler");
    storm = argc > 4 && !strcmp(argv[4], "storm");
    pid_t pg = getpgrp();
    sh = mmap(0, sizeof *sh, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
    if (sh == MAP_FAILED) return 2;
    /* Explicitly: a shell starts background jobs with SIGINT ignored. */
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = handler ? on_sig : SIG_DFL;
    sigaction(SIGTERM, &sa, 0);
    sigaction(SIGINT, &sa, 0);
    srand(getpid());
    long delay = rand() % 4 ? rand() % 2000 : rand() % 200000;
    pid_t kp = fork();
    if (kp < 0) return 2;
    if (kp == 0) {
        /* Outside our group, so a group kill spares us; dies with the parent. */
        pid_t parent = getppid();
        setpgid(0, 0);
        prctl(PR_SET_PDEATHSIG, SIGKILL);
        if (getppid() != parent) _exit(0);
        /* A few children in first, so the kill can land in any phase of one. */
        struct timespec d = {0, (rand() % 20) * 1000000L};
        nanosleep(&d, 0);
        int t;
        while ((t = __atomic_load_n(&sh->child_tid, __ATOMIC_ACQUIRE)) == 0) __builtin_ia32_pause();
        for (long i = delay; i > 0; i--) __builtin_ia32_pause();
        sh->sent = kill(group ? -pg : t, sig) == 0;
        /* storm: 199 more, 1 ms apart, as lab/jspawn.sh sends them. */
        for (int n = 1; storm && n < 200; n++) {
            struct timespec ms = {0, 1000000L};
            nanosleep(&ms, 0);
            int c = group ? -pg : __atomic_load_n(&sh->child_tid, __ATOMIC_ACQUIRE);
            if (c != 0) kill(c, sig);
        }
        __atomic_store_n(&sh->done, 1, __ATOMIC_RELEASE);
        _exit(0);
    }
    int st, bad = 0, died = 0;
    struct timespec t0, t;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    /* Until the kill is sent and 100 ms more. */
    for (;;) {
        __atomic_store_n(&sh->child_tid, 0, __ATOMIC_RELEASE);
        pid_t c = clone3_vfork();
        if (c < 0) { printf("FAIL clone3: %s\n", strerror(errno)); return 1; }
        while (waitpid(c, &st, 0) != c)
            if (errno != EINTR) { printf("FAIL wait: %s\n", strerror(errno)); return 1; }
        if (WIFSIGNALED(st) && WTERMSIG(st) == sig)
            died++;
        else if (!(WIFEXITED(st) && WEXITSTATUS(st) == 0)) {
            printf("FAIL child status %#x\n", st);
            bad = 1;
        }
        clock_gettime(CLOCK_MONOTONIC, &t);
        long ms = (t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000;
        if (ms > 3000) { printf("FAIL no kill in 3 s\n"); return 1; }
        static long done_at = -1;
        if (done_at < 0 && __atomic_load_n(&sh->done, __ATOMIC_ACQUIRE)) done_at = ms;
        if (done_at >= 0 && ms > done_at + 100) break;
    }
    waitpid(kp, &st, 0);
    /* Whether the signal landed: a child died of it, or a handler ran. */
    printf("sent %d died %d handled %d\n", sh->sent, died, handled);
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
