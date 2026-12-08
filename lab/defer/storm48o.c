/* storm48 [SIG [paced|unpaced [SECS]]]: one thread sigqueues SIG (default 48, DynamoRIO's suspend signal) to the
 * process without pause while main creates and joins 300 short-lived threads (or, with SECS, as many as it can in
 * SECS seconds, so that the run's length does not depend on how fast signals are delivered), so many arrive in threads
 * that are starting or exiting. It prints the joins done and the milliseconds main took for them.
 * A handler counts them. Exit 0 and "PASS" when every one sent arrived. With "paced", each is sent once the last has
 * arrived (at most 1 s apart), which leaves out DynamoRIO's known loss in a burst of queued real-time signals.
 * Each carries its sequence number: "inv" counts arrivals below the highest seen yet.  Natively the queue is FIFO,
 * but handlers in different threads race, so compare with the native count. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static int sig = 48;
static volatile int got, sent, stop, paced, inv, top = -1, joins; /* joins global: a hang dump reads it */
static void on_sig(int s, siginfo_t *si, void *uc) {
    (void)s; (void)uc;
    int v = si->si_value.sival_int, m = __atomic_load_n(&top, __ATOMIC_SEQ_CST);
    while (v > m && !__atomic_compare_exchange_n(&top, &m, v, 0, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST))
        ;
    if (v < m) __atomic_add_fetch(&inv, 1, __ATOMIC_SEQ_CST);
    __atomic_add_fetch(&got, 1, __ATOMIC_SEQ_CST);
}
static void *storm(void *a) {
    (void)a;
    while (!stop) {
        union sigval v = {.sival_int = sent};
        if (sigqueue(getpid(), sig, v) == 0) {
            int n = __atomic_add_fetch(&sent, 1, __ATOMIC_SEQ_CST);
            for (int us = 0; paced && us < 1000000 && __atomic_load_n(&got, __ATOMIC_SEQ_CST) < n; us += 10)
                usleep(10);
        } else
            sched_yield(); /* EAGAIN at RLIMIT_SIGPENDING */
    }
    return 0;
}
static void *brief(void *a) { return a; }
static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}
int main(int argc, char **argv) {
    if (argc > 1) sig = atoi(argv[1]);
    paced = argc > 2 && !strcmp(argv[2], "paced");
    struct sigaction sa = {0};
    sa.sa_sigaction = on_sig;
    sa.sa_flags = SA_RESTART | SA_SIGINFO;
    if (sigaction(sig, &sa, 0)) return 2;
    double secs = argc > 3 ? atof(argv[3]) : 0, t0 = now();
    pthread_t s, t;
    if (pthread_create(&s, 0, storm, 0)) return 2;
    while (secs > 0 ? now() - t0 < secs * 1e3 : joins < 300) {
        if (pthread_create(&t, 0, brief, 0)) return 2;
        pthread_join(t, 0);
        joins++;
    }
    double ms = now() - t0;
    stop = 1;
    pthread_join(s, 0);
    for (int w = 0; w < 5000 && got < sent; w++) usleep(1000);
    int ok = got == sent;
    printf("sent %d got %d inv %d joins %d ms %.0f\n%s\n", sent, got, inv, joins, ms,
           ok ? "PASS" : "FAIL");
    return !ok;
}
