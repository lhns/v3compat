/* reroute_once [SIG] [nowait]: the main thread blocks SIG (default SIGUSR1) and sends it to the process 100 times, one at a
 * time, while 4 threads have it unblocked: each must arrive once. Under DynamoRIO the kernel mostly picks the main
 * thread and DynamoRIO reroutes the signal (the fork's linux.signal_reroute_once). Prints "count N of 100"; exit 1
 * when N differs. With "nowait" the first goes before the threads have started (their mask still blocks it). */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

#define NT 4
#define N 100
static volatile int count, done, ready;
static void handler(int s) { (void)s; __atomic_add_fetch(&count, 1, __ATOMIC_SEQ_CST); }
static void sleep_ms(int ms) { struct timespec ts = {0, ms * 1000000L}; nanosleep(&ts, 0); }
static void *run(void *a) {
    (void)a;
    __atomic_add_fetch(&ready, 1, __ATOMIC_SEQ_CST);
    while (!__atomic_load_n(&done, __ATOMIC_SEQ_CST)) sleep_ms(10);
    return 0;
}

int main(int argc, char **argv) {
    int sig = argc > 1 ? atoi(argv[1]) : SIGUSR1;
    setvbuf(stdout, 0, _IONBF, 0);
    struct sigaction sa = {0};
    sa.sa_handler = handler;
    sigaction(sig, &sa, 0);
    pthread_t t[NT];
    for (int i = 0; i < NT; i++) pthread_create(&t[i], 0, run, 0);
    if (!(argc > 2 && argv[2][0] == 'n'))
        while (__atomic_load_n(&ready, __ATOMIC_SEQ_CST) < NT) sleep_ms(1);
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, sig);
    sigprocmask(SIG_BLOCK, &set, 0);
    for (int i = 0; i < N; i++) {
        kill(getpid(), sig);
        for (int ms = 0; ms < 10000 && __atomic_load_n(&count, __ATOMIC_SEQ_CST) <= i; ms++) sleep_ms(1);
    }
    sleep_ms(200);
    int c = __atomic_load_n(&count, __ATOMIC_SEQ_CST);
    printf("count %d of %d\n", c, N);
    __atomic_store_n(&done, 1, __ATOMIC_SEQ_CST);
    for (int i = 0; i < NT; i++) pthread_join(t[i], 0);
    return c != N;
}
