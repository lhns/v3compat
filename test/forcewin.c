/* forcewin MODE [trials]: a handled SIGUSR1 must act on main's blocking call once, as natively. MODE: susp
 * (sigsuspend), sleep (nanosleep 2 s), read (a pipe); "-r" appended gives the handler SA_RESTART. susp and sleep
 * are interrupted by a SIGCHLD storm (ignored by default), read by a storm of SIGALRM sent to the process, which
 * every thread blocks (a staged instance under DR). A thread sends SIGUSR1 20 ms into each call and, for read,
 * writes a byte at 50 ms. Under a lab fork build with DR_FORCE_RESTART_SIG=10, DR also sends SIGUSR1 to itself
 * each time it sets up a syscall restart, which puts a signal in the window before the syscall is re-entered.
 * Expected: susp, sleep, read and susp-r, sleep-r end with EINTR after exactly one handler run; read-r returns the
 * byte. A trial not ended within 3 s is a hang (exit 3); a wrong result exits 1. Prints PASS and exits 0 otherwise.
 * Without the hook (the ctest, read-r only) it is a storm test: a staged instance ends the read with our EINTR, and an
 * app signal pending with it must decide the restart (#73). */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static pid_t main_tid;
static int alrm, rd;
static volatile int stop, storm, got, trial, done_trial = -1, late_done = -1;
static int go[2], pfd[2];

static void on_usr1(int s) { (void)s; got++; }

static void pause_us(long us) {
    struct timespec d = {us / 1000000, (us % 1000000) * 1000};
    nanosleep(&d, 0);
}

static void *stormer(void *a) {
    (void)a;
    while (!stop) {
        if (storm) {
            if (alrm) kill(getpid(), SIGALRM);
            else syscall(SYS_tgkill, getpid(), main_tid, SIGCHLD);
        }
        pause_us(alrm ? 1000 : 50);
    }
    return 0;
}

static void *late(void *a) {
    (void)a;
    int t;
    while (read(go[0], &t, sizeof t) == sizeof t) {
        pause_us(20000);
        syscall(SYS_tgkill, getpid(), main_tid, SIGUSR1);
        if (rd) {
            pause_us(30000);
            if (write(pfd[1], "x", 1) != 1) _exit(2);
        }
        late_done = t;
    }
    return 0;
}

static void *watchdog(void *a) {
    (void)a;
    int last = -2, same = 0;
    for (;;) {
        pause_us(100000);
        if (done_trial == last) {
            if (++same == 30) {
                printf("HANG trial %d got %d\n", trial, got);
                fflush(stdout);
                _exit(3);
            }
        } else {
            last = done_trial;
            same = 0;
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "susp";
    int n = argc > 2 ? atoi(argv[2]) : 50;
    int restart = strstr(mode, "-r") != NULL;
    rd = !strncmp(mode, "read", 4);
    alrm = rd;
    main_tid = (pid_t)syscall(SYS_gettid);
    signal(SIGCHLD, SIG_DFL);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_usr1;
    sa.sa_flags = restart ? SA_RESTART : 0;
    sigaction(SIGUSR1, &sa, 0);
    /* Blocked in every thread (inherited), so the kernel holds it natively. */
    sigset_t al;
    sigemptyset(&al);
    sigaddset(&al, SIGALRM);
    sigprocmask(SIG_BLOCK, &al, 0);
    if (pipe(go) || pipe(pfd)) return 2;
    pthread_t st, lt, wd;
    pthread_create(&st, 0, stormer, 0);
    pthread_create(&lt, 0, late, 0);
    pthread_create(&wd, 0, watchdog, 0);
    sigset_t none;
    sigemptyset(&none);
    sigaddset(&none, SIGALRM);
    int bad = 0;
    for (trial = 0; trial < n; trial++) {
        got = 0;
        int t = trial;
        if (write(go[1], &t, sizeof t) != sizeof t) return 2;
        struct timespec d = {2, 0};
        char c;
        long r;
        storm = 1;
        if (!strncmp(mode, "susp", 4)) r = sigsuspend(&none);
        else if (!strncmp(mode, "sleep", 5)) r = nanosleep(&d, 0);
        else r = read(pfd[0], &c, 1);
        int e = errno;
        storm = 0;
        int g = got;
        int ok = rd && restart ? r == 1 && g >= 1 : r == -1 && e == EINTR && g == 1;
        if (!ok) {
            printf("WRONG trial %d: r=%ld errno=%d handler runs %d\n", trial, r, r == -1 ? e : 0, g);
            bad = 1;
        }
        while (late_done != trial) pause_us(1000);
        struct pollfd pf = {pfd[0], POLLIN, 0};
        while (poll(&pf, 1, 0) == 1 && read(pfd[0], &c, 1) == 1) {}
        done_trial = trial;
    }
    stop = 1;
    printf("%s\n", bad ? "FAILED" : "PASS");
    fflush(stdout);
    _exit(bad);
}
