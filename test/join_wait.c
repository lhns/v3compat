/* join_wait [SIG]: main sits in pthread_join while another thread sigtimedwaits for SIG
 * (default 48), blocked in every thread; a third thread sends SIG to the process 200
 * times with kill(), each once the last was taken.  Natively the kernel offers each to
 * main, the leader, which blocks it, so it stays pending for the waiter.  PASS last. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

#define N 200
static int sig = 48;
static volatile int taken, bad;
static sigset_t set;

static void *waiter(void *a) {
    (void)a;
    for (int i = 0; i < N; i++) {
        siginfo_t si;
        struct timespec ts = {5, 0};
        int got = sigtimedwait(&set, &si, &ts);
        if (got != sig) { printf("FAIL wait %d got %d errno %d\n", i, got, errno); bad = 1; break; }
        __atomic_add_fetch(&taken, 1, __ATOMIC_SEQ_CST);
    }
    return 0;
}

static void *sender(void *a) {
    (void)a;
    for (int i = 0; i < N && !bad; i++) {
        kill(getpid(), sig);
        for (int k = 0; __atomic_load_n(&taken, __ATOMIC_SEQ_CST) <= i && !bad && k < 6000000; k++)
            sched_yield();
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1) sig = atoi(argv[1]);
    sigemptyset(&set);
    sigaddset(&set, sig);
    pthread_sigmask(SIG_BLOCK, &set, 0);
    pthread_t w, s;
    if (pthread_create(&w, 0, waiter, 0) || pthread_create(&s, 0, sender, 0)) return 2;
    pthread_join(w, 0);
    pthread_join(s, 0);
    printf("taken %d\n%s\n", taken, bad || taken != N ? "FAIL" : "PASS");
    return bad || taken != N;
}
