/* hblock MODE SPIN: thread T is flooded with the app's signal 48 (DynamoRIO's suspend signal); T's handler of 48
 * runs under its own mask (48 blocked) and spins SPIN seconds (-1: forever) with no syscalls, so the flood piles up
 * behind it.  At 1 s main:
 *   exit:  exit_group(3).  Natively the process ends at once with status 3.
 *   flush: rewrites a code page that thread U executes (made writable, written, made read-only), waits until U sees it,
 *          prints the time it took, then exit_group(3).
 * Prints "main at" times on stdout. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile int got, ready, stop, useen;
static int spin_s;
static pthread_t t_thr;
static unsigned char *code;

static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}
static void on48(int s, siginfo_t *si, void *uc) {
    (void)s; (void)si; (void)uc;
    if (++got == 1) {
        double t0 = now();
        while (spin_s < 0 || now() - t0 < spin_s)
            ;
    }
}
static void *t_main(void *a) {
    (void)a;
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_UNBLOCK, &m, 0);
    ready = 1;
    volatile unsigned long x = 0;
    for (;;) x++;
    return 0;
}
static void *sender(void *a) {
    (void)a;
    while (!stop) {
        union sigval v = {.sival_int = 0};
        if (pthread_sigqueue(t_thr, 48, v) != 0) sched_yield();
    }
    return 0;
}
static void *u_main(void *a) {
    (void)a;
    int (*f)(void) = (int (*)(void))code;
    for (;;)
        if (f() == 2) useen = 1;
    return 0;
}
static void emit(int v) { /* mov eax, v; ret */
    code[0] = 0xb8;
    memcpy(code + 1, &v, 4);
    code[5] = 0xc3;
}
int main(int argc, char **argv) {
    int flush = argc > 1 && !strcmp(argv[1], "flush");
    spin_s = argc > 2 ? atoi(argv[2]) : 10;
    double t0 = now();
    struct sigaction sa = {0};
    sa.sa_sigaction = on48;
    sa.sa_flags = SA_SIGINFO; /* 48 blocked while its handler runs */
    sigaction(48, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0); /* main, the sender and U never take it */
    pthread_t u, snd;
    if (flush) {
        code = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
        emit(1);
        mprotect(code, 4096, PROT_READ | PROT_EXEC);
        pthread_create(&u, 0, u_main, 0);
    }
    pthread_create(&t_thr, 0, t_main, 0);
    while (!ready) usleep(100);
    pthread_create(&snd, 0, sender, 0);
    while (now() - t0 < 1.0) usleep(10000);
    printf("main at %.2f s: got %d\n", now() - t0, got);
    fflush(stdout);
    if (flush) {
        double f0 = now();
        mprotect(code, 4096, PROT_READ | PROT_WRITE | PROT_EXEC);
        emit(2);
        mprotect(code, 4096, PROT_READ | PROT_EXEC);
        while (!useen) usleep(1000);
        printf("flush seen after %.2f s\n", now() - f0);
        fflush(stdout);
    }
    syscall(SYS_exit_group, 3);
    return 0;
}
