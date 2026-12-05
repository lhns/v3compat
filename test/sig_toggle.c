/* sig_toggle [seconds]: the app blocks and unblocks SIGUSR1 in a loop while another thread sends it SIGUSR1 and a storm of
 * SIGCHLD (both handled) to that thread. A SIGUSR1 that arrives in DynamoRIO's code before a block is DR's to hold and moves
 * to the kernel at the block, changing DR's pending list while handlers record into it: a debug build asserts or crashes
 * if that is not exclusive. Prints "PASS" at the end; the counts only have to be plausible (received <= sent). */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile long got_usr1, got_chld, sent_usr1, stop;
static volatile int main_tid;
static void on_usr1(int s) { (void)s; __atomic_add_fetch(&got_usr1, 1, __ATOMIC_RELAXED); }
static void on_chld(int s) { (void)s; __atomic_add_fetch(&got_chld, 1, __ATOMIC_RELAXED); }

static void *sender(void *a) {
    (void)a;
    while (!__atomic_load_n(&stop, __ATOMIC_RELAXED)) {
        syscall(SYS_tgkill, getpid(), main_tid, SIGUSR1);
        sent_usr1++;
        for (int i = 0; i < 3; i++) syscall(SYS_tgkill, getpid(), main_tid, SIGCHLD);
        usleep(30); /* paced: the main thread must get to run between the bursts */
    }
    return 0;
}

int main(int argc, char **argv) {
    int secs = argc > 1 ? atoi(argv[1]) : 5;
    struct sigaction sa = {0};
    sa.sa_handler = on_usr1;
    sigaction(SIGUSR1, &sa, 0);
    sa.sa_handler = on_chld;
    sigaction(SIGCHLD, &sa, 0);
    sigset_t both, one;
    sigemptyset(&one);
    sigaddset(&one, SIGUSR1);
    sigemptyset(&both);
    sigaddset(&both, SIGUSR1);
    sigaddset(&both, SIGCHLD);
    main_tid = (int)syscall(SYS_gettid);
    pthread_sigmask(SIG_BLOCK, &both, 0); /* the sender inherits it */
    pthread_t t;
    pthread_create(&t, 0, sender, 0);
    pthread_sigmask(SIG_UNBLOCK, &both, 0);
    time_t end = time(0) + secs;
    long rounds = 0;
    while (time(0) < end) {
        for (int i = 0; i < 1000; i++) {
            pthread_sigmask(SIG_BLOCK, &one, 0);
            for (volatile int k = 0; k < 20; k++) {}
            pthread_sigmask(SIG_UNBLOCK, &one, 0);
            rounds++;
        }
    }
    __atomic_store_n(&stop, 1, __ATOMIC_RELAXED);
    pthread_join(t, 0);
    struct timespec ts = {0, 200000000};
    nanosleep(&ts, 0);
    printf("rounds %ld usr1 %ld of %ld sent, chld %ld\n", rounds, got_usr1, sent_usr1, got_chld);
    puts(got_usr1 <= sent_usr1 ? "PASS" : "FAIL");
    return got_usr1 > sent_usr1;
}
