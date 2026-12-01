/* ign_storm: a thread does fixed work (a loop, then 20,000 getpid) while another tgkills it with SIGTERM, which the
 * process ignores, as fast as it can. Natively the kernel drops each one when it is sent, so the work takes as long
 * as without the storm. Prints "work N ms" and "PASS". */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile pid_t worker_tid;
static volatile int stop;

static void *sender(void *a) {
    (void)a;
    while (!worker_tid) {}
    while (!stop) syscall(SYS_tgkill, getpid(), worker_tid, SIGTERM);
    return 0;
}

int main(void) {
    signal(SIGTERM, SIG_IGN);
    pthread_t s;
    if (pthread_create(&s, 0, sender, 0)) return 2;
    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    worker_tid = (pid_t)syscall(SYS_gettid);
    volatile unsigned long x = 0;
    for (unsigned long i = 0; i < 200000000UL; i++) x += i;
    for (int i = 0; i < 20000; i++) syscall(SYS_getpid);
    clock_gettime(CLOCK_MONOTONIC, &t1);
    stop = 1;
    pthread_join(s, 0);
    printf("work %ld ms\nPASS\n", (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000);
    return 0;
}
