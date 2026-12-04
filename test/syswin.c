/* A thread-directed signal that arrives just before a thread (re)starts a blocking
 * syscall must still reach its handler: natively the kernel ends the syscall with EINTR
 * when a signal is pending before it sleeps.  Sleepers wait in futex, nanosleep and a
 * pipe read; the main thread sends signals one at a time, the next as soon as the
 * handler acked the last (the thread is then restarting its syscall: the window).
 * A wait over 1 s for an ack is a hang.
 * Usage: syswin [iterations]  (default 3000 per sleeper); exit 1 on a hang.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <linux/futex.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile int acks;
static int futex_word;
static int pipefd[2];
static volatile pid_t tids[3];

static void
handler(int sig)
{
    __atomic_add_fetch(&acks, 1, __ATOMIC_SEQ_CST);
}

static void *
sleeper(void *arg)
{
    long kind = (long)arg;
    tids[kind] = syscall(SYS_gettid);
    for (;;) {
        if (kind == 0)
            syscall(SYS_futex, &futex_word, FUTEX_WAIT_PRIVATE, 0, NULL, NULL, 0);
        else if (kind == 1) {
            struct timespec ts = { 3600, 0 };
            nanosleep(&ts, NULL);
        } else {
            char c;
            read(pipefd[0], &c, 1);
        }
    }
    return NULL;
}

int
main(int argc, char **argv)
{
    int iters = argc > 1 ? atoi(argv[1]) : 3000;
    struct sigaction sa;
    pthread_t th[3];
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = handler;
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, NULL);
    pipe(pipefd);
    for (long i = 0; i < 3; i++)
        pthread_create(&th[i], NULL, sleeper, (void *)i);
    while (!tids[0] || !tids[1] || !tids[2])
        usleep(1000);
    usleep(100000);
    for (int n = 0; n < iters * 3; n++) {
        int want = acks + 1;
        struct timespec t0, t1;
        syscall(SYS_tgkill, getpid(), tids[n % 3], SIGUSR1);
        clock_gettime(CLOCK_MONOTONIC, &t0);
        while (acks < want) {
            clock_gettime(CLOCK_MONOTONIC, &t1);
            if (t1.tv_sec - t0.tv_sec >= 1) {
                printf("HANG at signal %d (sleeper %d)\n", n, n % 3);
                return 1;
            }
        }
    }
    printf("ok: %d signals\n", iters * 3);
    return 0;
}
