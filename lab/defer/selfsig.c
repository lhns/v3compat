/* selfsig [N]: one thread sends 48 to itself N times (tgkill) and counts handler runs: the cost of one delivery. */
#define _GNU_SOURCE
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>
#include <sys/syscall.h>
static volatile int got;
static void on_sig(int s) { (void)s; got++; }
int main(int argc, char **argv) {
    int n = argc > 1 ? atoi(argv[1]) : 200000;
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sigaction(48, &sa, 0);
    struct timespec a, b;
    clock_gettime(CLOCK_MONOTONIC, &a);
    pid_t p = getpid(), t = syscall(SYS_gettid);
    for (int i = 0; i < n; i++) syscall(SYS_tgkill, p, t, 48);
    while (got < n) usleep(100);
    clock_gettime(CLOCK_MONOTONIC, &b);
    double us = (b.tv_sec - a.tv_sec) * 1e6 + (b.tv_nsec - a.tv_nsec) / 1e3;
    printf("n %d us/delivery %.2f\n", n, us / n);
    return 0;
}
