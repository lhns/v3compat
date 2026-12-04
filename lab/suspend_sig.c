/* suspend_sig MODE [SIG] [burst]: the app uses real-time signal SIG (default 48, DynamoRIO's suspend signal) while
 * four threads spin, then _exits with them still running, which DynamoRIO's exit suspends. Prints one line per check
 * and "PASS" last, natively and translated alike. Signals go one at a time, each sent once the last has been taken:
 * DynamoRIO loses some of a burst of queued real-time signals, whatever their number (docs/plan.md). With "burst",
 * the 1000 go at once, unpaced, which shows that loss; a check then waits at most 5 s for a signal.
 * - handler: a handler counts SIG; a thread sigqueues it 1000 times to the process: each value arrives once.
 * - wait: SIG blocked in every thread; a thread sigqueues it 1000 times to the process: sigwaitinfo gets every
 *   value, in order.
 * - ign: SIG ignored; 1000 sent: none is pending afterwards. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/syscall.h>
#define ROLE(r) fprintf(stderr, "ROLE %s tid=%ld\n", r, (long)syscall(SYS_gettid))

#define N 1000
static int sig = 48, bad, ignored, burst;
static volatile int seen[N], count, taken;
static void check(const char *what, int ok) {
    printf("%s %s\n", what, ok ? "ok" : "FAIL");
    if (!ok) bad = 1;
}

static void on_sig(int s, siginfo_t *si, void *uc) {
    (void)s; (void)uc;
    int v = si->si_value.sival_int;
    if (v >= 0 && v < N) seen[v]++;
    __atomic_add_fetch(&count, 1, __ATOMIC_SEQ_CST);
    __atomic_add_fetch(&taken, 1, __ATOMIC_SEQ_CST);
}

static void *spin(void *arg) {
    (void)arg;
    ROLE("spin");
    for (volatile unsigned long i = 0;; i++) {}
    return 0;
}

static void *send_all(void *arg) {
    (void)arg;
    ROLE("send");
    for (int i = 0; i < N; i++) {
        union sigval v = {.sival_int = i};
        while (sigqueue(getpid(), sig, v) != 0) sched_yield(); /* EAGAIN at RLIMIT_SIGPENDING */
        while (!ignored && !burst && __atomic_load_n(&taken, __ATOMIC_SEQ_CST) <= i) sched_yield();
    }
    return 0;
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "handler";
    ROLE("main");
    if (argc > 2) sig = atoi(argv[2]);
    burst = argc > 3 && !strcmp(argv[3], "burst");
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, sig);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    if (!strcmp(mode, "handler")) {
        sa.sa_sigaction = on_sig;
        sa.sa_flags = SA_SIGINFO | SA_RESTART;
    } else if (!strcmp(mode, "wait")) {
        sa.sa_handler = SIG_DFL;
        pthread_sigmask(SIG_BLOCK, &set, 0); /* inherited by every thread created below */
    } else if (!strcmp(mode, "ign")) {
        sa.sa_handler = SIG_IGN;
        ignored = 1;
    } else {
        fprintf(stderr, "usage: suspend_sig handler|wait|ign [SIG]\n");
        return 2;
    }
    if (sigaction(sig, &sa, 0)) return 2;
    pthread_t t;
    for (int i = 0; i < 4; i++)
        if (pthread_create(&t, 0, spin, 0)) return 2;
    if (pthread_create(&t, 0, send_all, 0)) return 2;
    if (!strcmp(mode, "handler")) {
        pthread_join(t, 0);
        for (int ms = 0; ms < 5000 && __atomic_load_n(&count, __ATOMIC_SEQ_CST) < N; ms++) usleep(1000);
        int once = 1;
        for (int i = 0; i < N; i++) once &= seen[i] == 1;
        check("handler-each-once", once && count == N);
    } else if (!strcmp(mode, "wait")) {
        int inorder = 1;
        for (int i = 0; i < N; i++) {
            siginfo_t si;
            struct timespec ts = {5, 0};
            int got = sigtimedwait(&set, &si, &ts);
            if (got == sig && (si.si_errno != 0 || si.si_code != SI_QUEUE || si.si_value.sival_int != i))
                fprintf(stderr, "STOLE i=%d code=%d errno=%d val=%d pid=%d\n", i, si.si_code, si.si_errno,
                        si.si_value.sival_int, si.si_pid);
            if (got != sig) fprintf(stderr, "LOST i=%d got=%d\n", i, got);
            if (got != sig || si.si_value.sival_int != i || si.si_code != SI_QUEUE) inorder = 0;
            if (got != sig) break; /* lost: the rest would time out too */
            __atomic_add_fetch(&taken, 1, __ATOMIC_SEQ_CST);
        }
        check("wait-all-in-order", inorder);
        pthread_join(t, 0);
        sigset_t pend;
        sigpending(&pend);
        check("wait-none-left", !sigismember(&pend, sig));
    } else {
        pthread_join(t, 0);
        sigset_t pend;
        sigpending(&pend);
        check("ign-none-pending", !sigismember(&pend, sig));
    }
    printf("%s\n", bad ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(bad);
}
