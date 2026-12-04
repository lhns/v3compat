/* ignall: the daemon pattern. SIG_IGN on every signal 1..64 it may set, then four threads work while a fifth sends
 * the process 1000 of the ignored signals (DynamoRIO's suspend signal 48 among them); all join and main returns 0.
 * Prints PASS: natively and translated alike. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <unistd.h>
static volatile int stop;
static void *work(void *a) { (void)a; for (volatile unsigned long i = 0; !stop; i++) {} return 0; }
static void *send(void *a) {
    (void)a;
    int sigs[] = {48, SIGUSR1, SIGTERM, 40, SIGHUP, 60};
    for (int i = 0; i < 1000; i++) {
        union sigval v = {.sival_int = i};
        while (sigqueue(getpid(), sigs[i % 6], v) != 0) sched_yield();
        if (i % 50 == 0) usleep(1000);
    }
    return 0;
}
int main(void) {
    int set = 0;
    for (int s = 1; s <= 64; s++) {
        if (s == SIGKILL || s == SIGSTOP) continue;
        struct sigaction sa = {0};
        sa.sa_handler = SIG_IGN;
        if (sigaction(s, &sa, 0) == 0) set++;
    }
    pthread_t t[5];
    for (int i = 0; i < 4; i++) pthread_create(&t[i], 0, work, 0);
    pthread_create(&t[4], 0, send, 0);
    pthread_join(t[4], 0);
    stop = 1;
    for (int i = 0; i < 4; i++) pthread_join(t[i], 0);
    printf("ignored %d\nPASS\n", set);
    return 0;
}
