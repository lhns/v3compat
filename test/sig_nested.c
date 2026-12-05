/* sig_nested [rounds]: signals sent to a thread back to back, each arriving while the one
 * before is being delivered, must all reach their handlers, as natively.
 * pair: SIGUSR1 then SIGUSR2, both handled: both handlers run each round.
 * rt: 20 SIGRTMIN with values 0..19 queued to the thread (rt_tgsigqueueinfo): all 20 run there, in order.
 * held: the thread blocks SIGRTMIN, 12 are queued to it, then SIGUSR1: its handler runs.
 * The target thread is blocked in a read; the byte comes after the signals. The main thread blocks
 * SIGRTMIN: DynamoRIO takes an SI_QUEUE signal for a process-wide one and would hand it to another
 * thread while the target's handler runs (a separate defect, signal_is_process_wide()).
 * Prints one line per case and PASS, or FAIL lines. */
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

#define NRT 20
static volatile int n1, n2, nrt, rt_order_bad, seq[64], wrong_thread;
static volatile pid_t tid;
static volatile int hold;

static void on_usr(int s) {
    if (s == SIGUSR1)
        n1++;
    else
        n2++;
}

static void on_rt(int s, siginfo_t *si, void *uc) {
    (void)s;
    (void)uc;
    if (gettid() != tid) wrong_thread++;
    if (si->si_value.sival_int != nrt) rt_order_bad = 1;
    if (nrt < 64) seq[nrt] = si->si_value.sival_int;
    nrt++;
}

static int pfd[2];

static void *reader(void *a) {
    (void)a;
    char b;
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, SIGRTMIN);
    pthread_sigmask(hold ? SIG_BLOCK : SIG_UNBLOCK, &m, 0);
    tid = gettid();
    while (read(pfd[0], &b, 1) < 0 && errno == EINTR)
        ;
    return 0;
}

static void ms(int n) {
    struct timespec t = {0, n * 1000000L};
    while (nanosleep(&t, &t) != 0 && errno == EINTR)
        ;
}

static void start(pthread_t *t) {
    tid = 0;
    if (pipe(pfd)) exit(2);
    pthread_create(t, 0, reader, 0);
    while (tid == 0) ms(1);
    ms(10);
}

static void finish(pthread_t t) {
    ms(30);
    if (write(pfd[1], "x", 1) != 1) exit(2);
    pthread_join(t, 0);
    close(pfd[0]);
    close(pfd[1]);
}

int main(int argc, char **argv) {
    int rounds = argc > 1 ? atoi(argv[1]) : 50, bad = 0, ok;
    struct sigaction sa = {0};
    sa.sa_handler = on_usr;
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, 0);
    sigaction(SIGUSR2, &sa, 0);
    sa.sa_sigaction = on_rt;
    sa.sa_flags = SA_RESTART | SA_SIGINFO;
    sigaction(SIGRTMIN, &sa, 0);
    pthread_t t;
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, SIGRTMIN);
    pthread_sigmask(SIG_BLOCK, &m, 0);

    ok = 0;
    for (int r = 0; r < rounds; r++) {
        n1 = n2 = 0;
        start(&t);
        syscall(SYS_tgkill, getpid(), tid, SIGUSR1);
        syscall(SYS_tgkill, getpid(), tid, SIGUSR2);
        finish(t);
        if (n1 >= 1 && n2 >= 1)
            ok++;
        else if (bad++ < 10)
            printf("FAIL pair round %d: SIGUSR1 ran %d, SIGUSR2 ran %d\n", r, n1, n2);
    }
    printf("pair %d of %d\n", ok, rounds);

    ok = 0;
    for (int r = 0; r < rounds; r++) {
        nrt = 0;
        wrong_thread = 0;
        rt_order_bad = 0;
        start(&t);
        for (int i = 0; i < NRT; i++) {
            union sigval v = {.sival_int = i};
            siginfo_t si;
            memset(&si, 0, sizeof si);
            si.si_signo = SIGRTMIN;
            si.si_code = SI_QUEUE;
            si.si_pid = getpid();
            si.si_uid = getuid();
            si.si_value = v;
            syscall(SYS_rt_tgsigqueueinfo, getpid(), tid, SIGRTMIN, &si);
        }
        finish(t);
        if (nrt == NRT && !rt_order_bad && !wrong_thread)
            ok++;
        else if (bad++ < 10)
        {
            printf("FAIL rt round %d: %d of %d ran%s, %d on another thread:", r, nrt, NRT, rt_order_bad ? ", out of order" : "",
                   wrong_thread);
            for (int i = 0; i < nrt && i < 64; i++) printf(" %d", seq[i]);
            printf("\n");
        }
    }
    printf("rt %d of %d\n", ok, rounds);

    ok = 0;
    hold = 1;
    for (int r = 0; r < rounds; r++) {
        n1 = 0;
        start(&t);
        for (int i = 0; i < 12; i++) {
            siginfo_t si;
            memset(&si, 0, sizeof si);
            si.si_signo = SIGRTMIN;
            si.si_code = SI_QUEUE;
            si.si_pid = getpid();
            si.si_uid = getuid();
            syscall(SYS_rt_tgsigqueueinfo, getpid(), tid, SIGRTMIN, &si);
        }
        ms(10);
        syscall(SYS_tgkill, getpid(), tid, SIGUSR1);
        finish(t);
        if (n1 >= 1)
            ok++;
        else if (bad++ < 10)
            printf("FAIL held round %d: SIGUSR1 ran %d\n", r, n1);
    }
    printf("held %d of %d\n", ok, rounds);
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad != 0;
}
