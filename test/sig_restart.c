/* sig_restart [rounds [case]]: what a read blocked on an empty pipe returns when signals interrupt it, which must match
 * native Linux under DynamoRIO, whose signal handling keeps the interrupted syscall's context to restart it.
 * storm: SIGUSR1 handled with SA_RESTART, a burst of them: the read restarts and returns the byte.
 * eintr: SIGUSR2 handled without SA_RESTART: the read returns EINTR.
 * ign-restart: an ignored SIGCHLD, then SIGUSR1 (SA_RESTART): the read restarts.
 * ign-eintr: an ignored SIGCHLD, then SIGUSR2 (no SA_RESTART): the read returns EINTR.
 * ign-storm: a burst of ignored SIGCHLD, then a burst of SIGUSR1: the read restarts.
 * chld-storm: a burst of ignored SIGCHLD alone: the read is not interrupted.
 * chld-one: a burst of ignored SIGCHLD, then one SIGUSR1: its handler runs and the read restarts.
 * chld-io-eintr: an ignored SIGCHLD, then SIGIO (no SA_RESTART), a higher number delivered after it: EINTR.
 * Prints one line per case with the failures by kind, and PASS or FAILED; the first FAIL lines. */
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

static volatile long hits;
static void on_sig(int s) { (void)s; __atomic_add_fetch(&hits, 1, __ATOMIC_RELAXED); }

static int pfd[2];
static volatile pid_t reader_tid;
static volatile int rd_ret, rd_errno, rd_done;

static void *reader(void *a) {
    (void)a;
    char b;
    reader_tid = gettid();
    int r = read(pfd[0], &b, 1);
    rd_errno = errno;
    rd_ret = r;
    __atomic_store_n(&rd_done, 1, __ATOMIC_RELEASE);
    return 0;
}

static void ms(int n) {
    struct timespec t = {0, n * 1000000L};
    while (nanosleep(&t, &t) != 0 && errno == EINTR)
        ;
}

static void kick(int sig) { syscall(SYS_tgkill, getpid(), reader_tid, sig); }

/* One round: the reader blocks, the signals come, then a byte. Returns what read returned (1, or -errno). */
static int round_(const int *sigs, const int *cnt, int n) {
    pthread_t t;
    rd_done = 0;
    reader_tid = 0;
    if (pipe(pfd)) exit(2);
    pthread_create(&t, 0, reader, 0);
    while (reader_tid == 0) ms(1);
    ms(20); /* blocked in read by now */
    for (int i = 0; i < n; i++)
        for (int k = 0; k < cnt[i]; k++) kick(sigs[i]);
    ms(30);
    if (write(pfd[1], "x", 1) != 1) exit(2);
    pthread_join(t, 0);
    close(pfd[0]);
    close(pfd[1]);
    return rd_ret == 1 ? 1 : -rd_errno;
}

int main(int argc, char **argv) {
    int rounds = argc > 1 ? atoi(argv[1]) : 20, bad = 0;
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, 0);
    sa.sa_flags = 0;
    sigaction(SIGUSR2, &sa, 0);
    sigaction(SIGIO, &sa, 0);
    signal(SIGCHLD, SIG_DFL); /* ignored by default */
    struct {
        const char *name;
        int sigs[2], cnt[2], n, want, handled;
    } cases[] = {
        {"storm", {SIGUSR1}, {50}, 1, 1, 1},
        {"eintr", {SIGUSR2}, {1}, 1, -EINTR, 1},
        {"ign-restart", {SIGCHLD, SIGUSR1}, {1, 1}, 2, 1, 1},
        {"ign-eintr", {SIGCHLD, SIGUSR2}, {1, 1}, 2, -EINTR, 1},
        {"ign-storm", {SIGCHLD, SIGUSR1}, {50, 50}, 2, 1, 1},
        {"chld-storm", {SIGCHLD}, {50}, 1, 1, 0},
        {"chld-one", {SIGCHLD, SIGUSR1}, {50, 1}, 2, 1, 1},
        {"chld-io-eintr", {SIGCHLD, SIGIO}, {1, 1}, 2, -EINTR, 1},
    };
    for (unsigned c = 0; c < sizeof cases / sizeof cases[0]; c++) {
        if (argc > 2 && strcmp(argv[2], cases[c].name) != 0)
            continue;
        int ok = 0, wrong_ret = 0, wrong_hand = 0;
        for (int r = 0; r < rounds; r++) {
            long h0 = hits;
            int got = round_(cases[c].sigs, cases[c].cnt, cases[c].n);
            wrong_ret += got != cases[c].want;
            wrong_hand += (hits > h0) != cases[c].handled;
            if (got == cases[c].want && (hits > h0) == cases[c].handled)
                ok++;
            else if (bad++ < 10)
                printf("FAIL %s round %d: read returned %d (%s), handler ran %ld times\n", cases[c].name, r, got,
                       got < 0 ? strerror(-got) : "byte", hits - h0);
        }
        printf("%s %d of %d (wrong return %d, handler wrongly %s %d)\n", cases[c].name, ok, rounds, wrong_ret,
               cases[c].handled ? "not run" : "run", wrong_hand);
    }
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad != 0;
}
