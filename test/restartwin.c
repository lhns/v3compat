/* restartwin MODE [trials]: a handled SIGUSR1 sent while a thread tgkills main with SIGCHLD (ignored by default)
 * every 50 us must end main's blocking syscall with EINTR, as natively (#72: a signal in the window before DynamoRIO's
 * restarted syscall is re-entered; #74: SA_RESTART). MODE: susp (sigsuspend), pause, sleep (nanosleep 2 s); with
 * "-r" appended the handler has SA_RESTART, which none of these restart for. Each trial sends SIGUSR1 20 ms after
 * main says it is about to block. A trial not ended within 3 s is a hang (exit 3); a wrong result exits 1.
 * Prints PASS and exits 0 otherwise. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static pid_t main_tid;
static volatile int stop, got, trial, done_trial = -1;
static int go[2];

static void on_usr1(int s) { (void)s; got = 1; }

static void *stormer(void *a) {
    (void)a;
    struct timespec d = {0, 50000L};
    while (!stop) {
        syscall(SYS_tgkill, getpid(), main_tid, SIGCHLD);
        nanosleep(&d, 0);
    }
    return 0;
}

static void *late(void *a) {
    (void)a;
    char c;
    while (read(go[0], &c, 1) == 1) {
        struct timespec d = {0, 20000000L};
        nanosleep(&d, 0);
        syscall(SYS_tgkill, getpid(), main_tid, SIGUSR1);
    }
    return 0;
}

static void *watchdog(void *a) {
    (void)a;
    int last = -2, same = 0;
    for (;;) {
        struct timespec d = {0, 100000000L};
        nanosleep(&d, 0);
        if (done_trial == last) {
            if (++same == 30) {
                printf("HANG trial %d\n", trial);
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
    int n = argc > 2 ? atoi(argv[2]) : 100;
    int restart = strstr(mode, "-r") != NULL;
    main_tid = (pid_t)syscall(SYS_gettid);
    signal(SIGCHLD, SIG_DFL);
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_usr1;
    sa.sa_flags = restart ? SA_RESTART : 0;
    sigaction(SIGUSR1, &sa, 0);
    if (pipe(go)) return 2;
    pthread_t st, lt, wd;
    pthread_create(&st, 0, stormer, 0);
    pthread_create(&lt, 0, late, 0);
    pthread_create(&wd, 0, watchdog, 0);
    sigset_t none;
    sigemptyset(&none);
    int bad = 0;
    for (trial = 0; trial < n; trial++) {
        got = 0;
        if (write(go[1], "x", 1) != 1) return 2;
        struct timespec t0, t1, d = {2, 0};
        clock_gettime(CLOCK_MONOTONIC, &t0);
        long r;
        if (!strncmp(mode, "susp", 4)) r = sigsuspend(&none);
        else if (!strncmp(mode, "pause", 5)) r = pause();
        else r = nanosleep(&d, 0);
        int e = errno;
        clock_gettime(CLOCK_MONOTONIC, &t1);
        long ms = (t1.tv_sec - t0.tv_sec) * 1000 + (t1.tv_nsec - t0.tv_nsec) / 1000000;
        if (r != -1 || e != EINTR || !got || ms > 1000) {
            printf("WRONG trial %d: r=%ld errno=%d got=%d %ldms\n", trial, r, r == -1 ? e : 0, got, ms);
            bad = 1;
        }
        done_trial = trial;
    }
    stop = 1;
    printf("%s\n", bad ? "FAILED" : "PASS");
    fflush(stdout);
    _exit(bad);
}
