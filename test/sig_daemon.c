/* sig_daemon [WAIT [FROM [ROUNDS]]]: the daemon shape. Every thread blocks SIGTERM, one thread waits for it, main
 * spins, and SIGTERM is sent to the process. Each round must end within 5 s, as natively.
 * WAIT: sigwaitinfo (default), sigtimedwait, sigwait, signalfd (a read of a signalfd for SIGTERM).
 * FROM: proc (default: kill from a forked process) or thread (kill from another thread of this process).
 * Prints "daemon WAIT FROM N of M" and PASS or FAIL. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/signalfd.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile int got;
static const char *how = "sigwaitinfo";
static sigset_t set;
static int sfd = -1;

static void *waiter(void *a) {
    (void)a;
    int s = 0;
    if (!strcmp(how, "sigwaitinfo")) {
        siginfo_t si;
        s = sigwaitinfo(&set, &si);
    } else if (!strcmp(how, "sigtimedwait")) {
        siginfo_t si;
        struct timespec t = {30, 0};
        s = sigtimedwait(&set, &si, &t);
    } else if (!strcmp(how, "sigwait")) {
        if (sigwait(&set, &s) != 0) s = -1;
    } else {
        struct signalfd_siginfo fi;
        if (read(sfd, &fi, sizeof fi) == sizeof fi) s = fi.ssi_signo;
    }
    if (s == SIGTERM) got = 1;
    return 0;
}

static void ms(int n) {
    struct timespec d = {0, n * 1000000L};
    nanosleep(&d, 0);
}

static void *sender(void *a) {
    ms(20);
    kill(*(pid_t *)a, SIGTERM);
    return 0;
}

static double now(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec / 1e9;
}

int main(int argc, char **argv) {
    if (argc > 1) how = argv[1];
    const char *from = argc > 2 ? argv[2] : "proc";
    int rounds = argc > 3 ? atoi(argv[3]) : 1, ok = 0;
    sigemptyset(&set);
    sigaddset(&set, SIGTERM);
    pthread_sigmask(SIG_BLOCK, &set, 0); /* inherited by every thread */
    if (!strcmp(how, "signalfd") && (sfd = signalfd(-1, &set, 0)) < 0) return 2;
    pid_t me = getpid();
    for (int r = 0; r < rounds; r++) {
        got = 0;
        pthread_t t, s;
        pthread_create(&t, 0, waiter, 0);
        pid_t k = 0;
        if (!strcmp(from, "thread"))
            pthread_create(&s, 0, sender, &me);
        else if ((k = fork()) == 0) {
            sender(&me);
            _exit(0);
        }
        double end = now() + 5;
        while (!got && now() < end) {} /* main spins */
        if (k > 0) waitpid(k, 0, 0);
        else pthread_join(s, 0);
        if (!got) {
            printf("FAIL round %d: %s did not return within 5 s\n", r, how);
            break; /* the stuck waiter would take the next round's SIGTERM */
        }
        pthread_join(t, 0);
        ok++;
    }
    printf("daemon %s %s %d of %d\n%s\n", how, from, ok, rounds, ok == rounds ? "PASS" : "FAIL");
    fflush(stdout);
    _exit(ok != rounds);
}
