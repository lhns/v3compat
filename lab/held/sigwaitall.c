/* sigwaitall: a thread blocks every signal and takes those sent to it with sigwait(), as a dedicated signal thread
 * does, while main churns threads and maps, runs and unmaps code (each unmap a flush under DynamoRIO). Each round,
 * main sends the thread SIGUSR1, SIGUSR2, SIGURG, 40 and 41 twice, out of order, while it is not waiting; its
 * sigwait()s must return them in the kernel's order: 10, 12, 23, 40, 41, 41. SIGURG, ignored by default, is the one
 * the kernel itself holds under DynamoRIO. Then main _exits with the thread in sigwait() on the
 * full set, which DynamoRIO's exit suspends with its own signal (48). Prints "PASS" last; a hang is a wait or exit
 * that took a suspend of DynamoRIO's. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

#define ROUNDS 100
#define NSIG_ROUND 6
static const int sent[NSIG_ROUND] = {41, SIGUSR2, 40, SIGURG, 41, SIGUSR1};
static const int want[NSIG_ROUND] = {SIGUSR1, SIGUSR2, SIGURG, 40, 41, 41};
static volatile int round_go, round_done, bad;
static volatile pid_t waiter_tid;

static void *waiter(void *arg) {
    (void)arg;
    sigset_t all;
    sigfillset(&all);
    waiter_tid = syscall(SYS_gettid);
    for (int r = 1; r <= ROUNDS; r++) {
        while (__atomic_load_n(&round_go, __ATOMIC_SEQ_CST) < r) {}
        for (int i = 0; i < NSIG_ROUND; i++) {
            int s = 0;
            if (sigwait(&all, &s) != 0 || s != want[i]) {
                fprintf(stderr, "ORDER round %d: got %d, want %d\n", r, s, want[i]);
                bad = 1;
            }
        }
        __atomic_store_n(&round_done, r, __ATOMIC_SEQ_CST);
    }
    for (;;) {
        int s;
        sigwait(&all, &s);
        fprintf(stderr, "EXTRA %d\n", s);
        bad = 1;
    }
    return 0;
}

static void *nop(void *arg) { return arg; }

static void flush_some(void) {
    for (int i = 0; i < 20; i++) {
        unsigned char *p = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        if (p == MAP_FAILED) return;
        p[0] = 0xc3; /* ret */
        ((void (*)(void))p)();
        munmap(p, 4096);
    }
}

int main(void) {
    sigset_t all;
    sigfillset(&all);
    pthread_sigmask(SIG_BLOCK, &all, 0); /* inherited by every thread */
    pthread_t t;
    if (pthread_create(&t, 0, waiter, 0)) return 2;
    while (!waiter_tid) {}
    for (int r = 1; r <= ROUNDS && !bad; r++) {
        for (int i = 0; i < NSIG_ROUND; i++) {
            siginfo_t si;
            memset(&si, 0, sizeof si);
            si.si_signo = sent[i];
            si.si_code = SI_QUEUE;
            si.si_pid = getpid();
            si.si_value.sival_int = i;
            syscall(SYS_rt_tgsigqueueinfo, getpid(), waiter_tid, sent[i], &si);
        }
        __atomic_store_n(&round_go, r, __ATOMIC_SEQ_CST);
        struct timespec t0, now;
        clock_gettime(CLOCK_MONOTONIC, &t0);
        while (__atomic_load_n(&round_done, __ATOMIC_SEQ_CST) < r) {
            pthread_t c;
            if (pthread_create(&c, 0, nop, 0) == 0) pthread_join(c, 0);
            flush_some();
            clock_gettime(CLOCK_MONOTONIC, &now);
            if (now.tv_sec - t0.tv_sec > 5) {
                fprintf(stderr, "LOST round %d: the waiter is stuck\n", r);
                bad = 1;
                break;
            }
        }
    }
    printf("%s\n", bad ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(bad);
}
