/* reroute_td [SIG]: thread A blocks SIG, thread B has it unblocked with a handler, main blocks it. Main sends 50 to A alone
 * with pthread_sigqueue (rt_tgsigqueueinfo, each carrying its number). Natively all stay pending for A: B gets none, and
 * A's sigtimedwait then takes them all (1 for a non-real-time SIG, which does not queue), with zeros past SI_QUEUE's
 * fields. Under DR, SIG 48 (our suspend signal) used to be taken as the process's and rerouted to B (#77).
 * PASS and exit 0 when that holds; FAIL (exit 1) or HANG from the watchdog after 20 s (exit 3) otherwise. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int sig;
static volatile int bgot, ready, sent, taken, bad;

static void h(int s) { (void)s; __atomic_add_fetch(&bgot, 1, __ATOMIC_SEQ_CST); }

static void *tb(void *x) {
    (void)x;
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, sig);
    pthread_sigmask(SIG_UNBLOCK, &m, 0);
    __atomic_add_fetch(&ready, 1, __ATOMIC_SEQ_CST);
    while (!sent) usleep(1000);
    usleep(300000);
    return 0;
}

static void *ta(void *x) {
    (void)x;
    __atomic_add_fetch(&ready, 1, __ATOMIC_SEQ_CST);
    while (!sent) usleep(1000);
    usleep(300000);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, sig);
    siginfo_t si;
    struct timespec z = {0, 0};
    while (sigtimedwait(&m, &si, &z) == sig) {
        taken++;
        for (int i = 32; i < 48; i++)
            if (((unsigned char *)&si)[i]) bad = 1;
    }
    return 0;
}

static void *watchdog(void *x) {
    (void)x;
    struct timespec d = {20, 0};
    while (nanosleep(&d, &d) == -1 && errno == EINTR) {}
    printf("HANG sig %d: B got %d, A took %d\n", sig, bgot, taken);
    fflush(stdout);
    _exit(3);
}

int main(int argc, char **argv) {
    sig = argc > 1 ? atoi(argv[1]) : 48;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = h;
    sigaction(sig, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, sig);
    pthread_sigmask(SIG_BLOCK, &m, 0);
    pthread_t a, b, w;
    pthread_create(&w, 0, watchdog, 0);
    pthread_create(&a, 0, ta, 0);
    pthread_create(&b, 0, tb, 0);
    while (ready < 2) usleep(1000);
    for (int i = 0; i < 50; i++) {
        union sigval v = {.sival_int = i};
        pthread_sigqueue(a, sig, v);
        usleep(200);
    }
    sent = 1;
    pthread_join(a, 0);
    pthread_join(b, 0);
    int want = sig >= SIGRTMIN ? 50 : 1, ok = bgot == 0 && taken == want && !bad;
    printf("sig %d: B got %d, A took %d (want %d), tag bytes %s\n%s\n", sig, bgot, taken, want, bad ? "nonzero" : "zero",
           ok ? "PASS" : "FAIL");
    fflush(stdout);
    _exit(!ok);
}
