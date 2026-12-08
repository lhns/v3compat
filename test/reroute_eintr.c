/* reroute_eintr [trials]: main, which blocks SIGALRM, reads a pipe while a helper thread has SIGALRM unblocked with a
 * handler. Another thread sends SIGALRM to the process 20 ms into each read and writes a byte at 50 ms. Natively the
 * signal goes to the helper and main's read returns the byte. Under DR the kernel may pick main (DR keeps the alarms
 * unblocked); DR then reroutes the signal to the helper, and main's read must still return the byte, not EINTR.
 * A wrong result exits 1, a trial not ended within 3 s (watchdog thread) exits 3; "PASS" and exit 0 otherwise (#75). */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static volatile int got, done_trial = -1, trial;
static int go[2], pfd[2];

static void on_alrm(int s) { (void)s; got++; }

static void pause_us(long us) {
    struct timespec d = {us / 1000000, (us % 1000000) * 1000};
    while (nanosleep(&d, &d) == -1 && errno == EINTR) {}
}

static void *helper(void *a) {
    (void)a;
    sigset_t al;
    sigemptyset(&al);
    sigaddset(&al, SIGALRM);
    pthread_sigmask(SIG_UNBLOCK, &al, 0);
    for (;;) pause();
    return 0;
}

static void *sender(void *a) {
    (void)a;
    int t;
    while (read(go[0], &t, sizeof t) == sizeof t) {
        pause_us(20000);
        kill(getpid(), SIGALRM);
        pause_us(30000);
        if (write(pfd[1], "x", 1) != 1) _exit(2);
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
    int n = argc > 1 ? atoi(argv[1]) : 20;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_alrm;
    sigaction(SIGALRM, &sa, 0);
    sigset_t al;
    sigemptyset(&al);
    sigaddset(&al, SIGALRM);
    sigprocmask(SIG_BLOCK, &al, 0);
    if (pipe(go) || pipe(pfd)) return 2;
    pthread_t h, s, w;
    pthread_create(&h, 0, helper, 0);
    pthread_create(&s, 0, sender, 0);
    pthread_create(&w, 0, watchdog, 0);
    pause_us(100000); /* every thread started */
    int bad = 0;
    for (trial = 0; trial < n; trial++) {
        int t = trial, before = got;
        char c;
        if (write(go[1], &t, sizeof t) != sizeof t) return 2;
        long r = read(pfd[0], &c, 1);
        int e = errno;
        while (got == before) pause_us(1000);
        if (r != 1) {
            printf("WRONG trial %d: r=%ld errno=%d\n", trial, r, r == -1 ? e : 0);
            bad = 1;
        }
        done_trial = trial;
    }
    printf("%s\n", bad ? "FAILED" : "PASS");
    fflush(stdout);
    _exit(bad);
}
