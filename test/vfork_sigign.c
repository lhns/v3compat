/* vfork_sigign [runs] [ign|handler] [vfork]: vfork children are sent SIGTERM from their creation on, before they exec
 * /bin/true. With ign the parent ignores SIGTERM (set at run time), with handler it handles it; either way natively no
 * child dies of it: an ignored signal stays ignored in the child, and a handled one runs the handler there (shared
 * memory) and returns. With ign the sends go on past the exec (an ignored signal stays ignored there too); with handler
 * the child stops them and lets the last one sent arrive first, as exec resets a handled signal. Same output
 * natively and translated: "PASS" as the last line. With vfork the children come from SYS_vfork (glibc's vfork()) rather
 * than clone3, and the signals go to the test's own process group. With handler the sender pauses between sends
 * (SEND_GAP): handled one by one under a translator, an unpaced storm all but stopped the child (up to 40 s a run
 * on CI against 0.6 s paced); the children must still handle at least 2 signals a run on average. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <unistd.h>

#define F_VM 0x100ull
#define F_VFORK 0x4000ull
#define F_PARENT_SETTID 0x100000ull

struct args { uint64_t flags, pidfd, child_tid, parent_tid, exit_signal, stack, stack_size, tls; };

/* stop_req and stop_ack hold the run's number (from 1), not a flag: a flag the parent clears and the next child sets
 * again can be missed by the sender, which then waits for a clear while the child waits for an ack (a hang). */
#define SEND_GAP 500 /* pauses between two sends, with handler */
static volatile int in_vfork, child_tid, handled, run_no, stop_req, stop_ack, use_handler, main_tid;
static char *const targv[] = {"true", 0};
static char *const tenv[] = {0};

/* Counts the signals the child handles: with vfork the parent gets them too (sent to the process group). */
static void on_term(int s) {
    long t;
    (void)s;
    __asm__ volatile("syscall" : "=a"(t) : "a"(SYS_gettid) : "rcx", "r11", "memory");
    if (t != main_tid) handled++;
}

/* Raw syscalls only, as it shares the parent's memory. A short spin first, so signals land in the child's own code
 * as well as in its start. */
static __attribute__((noreturn)) void child(void) {
    long r;
    for (volatile int i = 0; i < 20000; i++) {}
    if (use_handler) {
        __atomic_store_n(&stop_req, run_no, __ATOMIC_RELEASE);
        while (__atomic_load_n(&stop_ack, __ATOMIC_ACQUIRE) != run_no) __builtin_ia32_pause();
        /* Standard signals do not queue: wait until none is pending, so each one sent is handled before the exec. */
        for (long i = 0; i < 50000000; i++) {
            unsigned long pend = 0;
            __asm__ volatile("syscall" : "=a"(r) : "a"(SYS_rt_sigpending), "D"(&pend), "S"(8) : "rcx", "r11", "memory");
            if (r != 0 || !(pend & (1ul << (SIGTERM - 1)))) break;
            __builtin_ia32_pause();
        }
    }
    __asm__ volatile("syscall" : "=a"(r) : "a"(SYS_execve), "D"("/bin/true"), "S"(targv), "d"(tenv) : "rcx", "r11", "memory");
    __asm__ volatile("syscall" : : "a"(SYS_exit_group), "D"(127) : "rcx", "r11", "memory");
    __builtin_unreachable();
}

/* The kernel stores the child's id before the child runs, so the sender can strike before its first instruction. */
static pid_t clone3_vfork(void) {
    static char stack[65536] __attribute__((aligned(16)));
    struct args ca;
    long r;
    register long r8 __asm__("r8") = (long)child;
    memset(&ca, 0, sizeof ca);
    ca.flags = F_VM | F_VFORK | F_PARENT_SETTID;
    ca.parent_tid = (uint64_t)&child_tid;
    ca.exit_signal = SIGCHLD;
    ca.stack = (uint64_t)stack;
    ca.stack_size = sizeof stack;
    __asm__ volatile("syscall\n test %%rax,%%rax\n jnz 1f\n call *%%r8\n 1:\n"
                     : "=a"(r) : "0"(SYS_clone3), "D"(&ca), "S"(sizeof ca), "r"(r8) : "rcx", "r11", "rdx", "memory");
    return r < 0 ? (errno = (int)-r, -1) : (pid_t)r;
}

/* SYS_vfork: the child's id is not known before it runs. */
static pid_t sys_vfork(void) {
    long r;
    register long r8 __asm__("r8") = (long)child;
    __asm__ volatile("syscall\n test %%rax,%%rax\n jnz 1f\n call *%%r8\n 1:\n"
                     : "=a"(r) : "0"(SYS_vfork), "r"(r8) : "rcx", "r11", "memory");
    return r < 0 ? (errno = (int)-r, -1) : (pid_t)r;
}

/* Sends SIGTERM to the current child until the parent is let go (child_tid back to 0). */
static void *sender(void *a) {
    (void)a;
    for (;;) {
        /* No sends while a stop is requested. The parent clears the child's id before the request, so read the
         * request first: an id read after it is never the exec'ed child's. */
        int r = __atomic_load_n(&stop_req, __ATOMIC_ACQUIRE);
        int t = __atomic_load_n(&child_tid, __ATOMIC_ACQUIRE);
        if (t < 0) return 0;
        if (r) {
            __atomic_store_n(&stop_ack, r, __ATOMIC_RELEASE);
            __builtin_ia32_pause();
            continue;
        }
        if (t > 0) kill(t, SIGTERM);
        else if (__atomic_load_n(&in_vfork, __ATOMIC_ACQUIRE)) kill(0, SIGTERM);
        else { __builtin_ia32_pause(); continue; }
        if (use_handler)
            for (int i = SEND_GAP; i > 0; i--) __builtin_ia32_pause();
    }
}

int main(int argc, char **argv) {
    int runs = argc > 1 ? atoi(argv[1]) : 300;
    int by_sig = 0, by_exec = 0, bad = 0, st, aborted = 0, termed = 0;
    struct sigaction sa;
    pthread_t s;
    use_handler = argc > 2 && !strcmp(argv[2], "handler");
    int by_vfork = argc > 3 && !strcmp(argv[3], "vfork");
    main_tid = (int)syscall(SYS_gettid);
    int fewest = -1, total = 0;
    if (by_vfork && setpgid(0, 0)) return 2;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = use_handler ? on_term : SIG_IGN;
    if (sigaction(SIGTERM, &sa, 0)) return 2;
    if (pthread_create(&s, 0, sender, 0)) return 2;
    for (int i = 0; i < runs; i++) {
        handled = 0;
        run_no = i + 1;
        if (by_vfork) __atomic_store_n(&in_vfork, 1, __ATOMIC_RELEASE);
        pid_t c = by_vfork ? sys_vfork() : clone3_vfork();
        __atomic_store_n(&in_vfork, 0, __ATOMIC_RELEASE);
        if (c < 0) { printf("FAIL clone3: %s\n", strerror(errno)); return 1; }
        __atomic_store_n(&child_tid, 0, __ATOMIC_RELEASE);
        __atomic_store_n(&stop_req, 0, __ATOMIC_RELEASE);
        if (waitpid(c, &st, 0) != c) { printf("FAIL wait: %s\n", strerror(errno)); return 1; }
        if (fewest < 0 || handled < fewest) fewest = handled;
        total += handled;
        if (WIFEXITED(st) && WEXITSTATUS(st) == 0) by_exec++;
        else {
            by_sig++;
            if (WIFEXITED(st) && WEXITSTATUS(st) == 40) aborted++; /* the translator's "cannot handle" exit */
            if (WIFSIGNALED(st) && WTERMSIG(st) == SIGTERM) termed++;
            if (by_sig <= 5) printf("FAIL child %d status %#x\n", i, st);
            bad = 1;
        }
    }
    __atomic_store_n(&child_tid, -1, __ATOMIC_RELEASE);
    pthread_join(s, 0);
    printf("died: %d with status 40, %d of SIGTERM, %d otherwise\n", aborted, termed, by_sig - aborted - termed);
    printf("ok %d exec'ed, %d died\n", by_exec, by_sig);
    if (use_handler) {
        printf("handled by a child: fewest %d, %d in all\n", fewest, total);
        if (total < 2 * runs) {
            printf("FAIL fewer than 2 signals a run handled\n");
            bad = 1;
        }
    }
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
