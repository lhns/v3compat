/* sig_late [WAIT [N [GAP]]]: i#6105, is a wakeup lost? A thread sits in a blocking call that only ends at the
 * finish (WAIT: read (default), futex, epoll, nanosleep, wait4), or loops on mmap/munmap (mmap: non-ignorable
 * syscalls). Another thread keeps it busy with ignored SIGCHLD, each one going through DynamoRIO's syscall path,
 * and the main thread sends it N (default 500) handled SIGUSR1 (SA_RESTART), one at a time, a random 0 to GAP
 * (default 2000) us apart. Natively each handler runs at once: one that takes over 1 s is late, over 10 s lost.
 * Prints "late WAIT gap GAP us: L of N, lost X (worst MS ms)" and PASS or FAIL.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/mman.h>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile int hits, stop, fut;
static volatile pid_t tid;
static int pfd[2];
static pid_t kid;
static const char *how = "read";

static void on(int s) { (void)s; __atomic_add_fetch(&hits, 1, __ATOMIC_SEQ_CST); }

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

static void *waiter(void *a) {
    (void)a;
    tid = syscall(SYS_gettid);
    if (!strcmp(how, "read")) {
        char b;
        while (read(pfd[0], &b, 1) < 0) {}
    } else if (!strcmp(how, "futex")) {
        while (!stop) syscall(SYS_futex, &fut, FUTEX_WAIT_PRIVATE, 0, 0, 0, 0);
    } else if (!strcmp(how, "epoll")) {
        int ep = epoll_create1(0);
        struct epoll_event ev = {.events = EPOLLIN};
        epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);
        while (!stop) epoll_wait(ep, &ev, 1, -1);
    } else if (!strcmp(how, "wait4")) {
        int st;
        while (wait4(kid, &st, 0, 0) < 0 && errno == EINTR) {}
    } else if (!strcmp(how, "mmap")) {
        while (!stop) {
            void *p = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
            if (p != MAP_FAILED) munmap(p, 4096);
        }
    } else {
        while (!stop) {
            struct timespec t = {100, 0};
            nanosleep(&t, 0);
        }
    }
    return 0;
}

static void *chld(void *a) {
    (void)a;
    while (!stop) {
        syscall(SYS_tgkill, getpid(), tid, SIGCHLD);
        struct timespec t = {0, 50000};
        nanosleep(&t, 0);
    }
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1) how = argv[1];
    int n = argc > 2 ? atoi(argv[2]) : 500, gap = argc > 3 ? atoi(argv[3]) : 2000, late = 0, lost = 0;
    double worst = 0;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on;
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, 0);
    signal(SIGCHLD, SIG_DFL);
    if (pipe(pfd)) return 2;
    if (!strcmp(how, "wait4") && (kid = fork()) == 0) {
        pause();
        _exit(0);
    }
    pthread_t w, c;
    pthread_create(&w, 0, waiter, 0);
    while (!tid) {}
    pthread_create(&c, 0, chld, 0);
    for (int i = 0; i < n; i++) {
        struct timespec g = {0, (rand() % gap) * 1000L};
        nanosleep(&g, 0);
        int h0 = hits;
        double t0 = now();
        syscall(SYS_tgkill, getpid(), tid, SIGUSR1);
        while (hits == h0 && now() - t0 < 1) {}
        double d = now() - t0;
        if (d > worst) worst = d;
        if (hits == h0) late++;
        while (hits == h0 && now() - t0 < 10) {} /* let a late one land before the next */
        if (hits == h0 && ++lost == 5) break; /* enough to tell; spare the job */
    }
    stop = 1;
    fut = 1;
    syscall(SYS_futex, &fut, FUTEX_WAKE_PRIVATE, 1, 0, 0, 0);
    if (write(pfd[1], "x", 1) != 1) return 2;
    if (kid > 0) kill(kid, SIGKILL);
    syscall(SYS_tgkill, getpid(), tid, SIGUSR1); /* ends a nanosleep or epoll_wait loop */
    pthread_join(c, 0);
    pthread_join(w, 0);
    printf("late %s gap %d us: %d of %d, lost %d (worst %.1f ms)\n%s\n", how, gap, late, n, lost,
           worst * 1000, late ? "FAIL" : "PASS");
    return late != 0;
}
