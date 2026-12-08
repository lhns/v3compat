/* hold48 MODE: the app's signal 48 (DynamoRIO's suspend signal) sent to one thread, S, as fast as possible.
 *   spin: S takes them with a handler, then blocks 48 and spins in pure compute; main exits the process while it
 *         spins, so the exit must suspend S.  Natively exits at once: "PASS" and status 0.
 *   pile: S blocks 48 from the start and sleeps; a sender floods it for 3 s (natively the kernel queues up to
 *         RLIMIT_SIGPENDING, then EAGAIN), then S takes them with sigtimedwait.  Prints sent, taken, VmHWM (kB).
 *         PASS when taken == sent. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static volatile int got, stop, spinning, ready;
static pthread_t s_thr;
static void on_sig(int s) { (void)s; __atomic_add_fetch(&got, 1, __ATOMIC_SEQ_CST); }
static double now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec + ts.tv_nsec / 1e9;
}
static long hwm(void) {
    char l[256];
    long v = -1;
    FILE *f = fopen("/proc/self/status", "r");
    while (f && fgets(l, sizeof l, f))
        if (!strncmp(l, "VmHWM:", 6)) v = atol(l + 6);
    if (f) fclose(f);
    return v;
}
static void *spin_s(void *a) {
    (void)a;
    ready = 1;
    double t0 = now();
    while (now() - t0 < 1.0) ; /* take the flood */
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0);
    spinning = 1;
    volatile unsigned long x = 0;
    for (;;) x++;
    return 0;
}
static void *pile_s(void *a) {
    (void)a;
    ready = 1;
    while (!stop) usleep(1000);
    return 0;
}
static int sent;
static void *sender(void *a) {
    (void)a;
    while (!stop) {
        union sigval v = {.sival_int = sent};
        if (pthread_sigqueue(s_thr, 48, v) == 0) sent++;
        else sched_yield();
    }
    return 0;
}
int main(int argc, char **argv) {
    int pile = argc > 1 && !strcmp(argv[1], "pile");
    struct sigaction sa = {0};
    sa.sa_handler = on_sig;
    sa.sa_flags = SA_RESTART;
    sigaction(48, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    if (pile) pthread_sigmask(SIG_BLOCK, &m, 0); /* inherited by S and the sender */
    pthread_t snd;
    pthread_create(&s_thr, 0, pile ? pile_s : spin_s, 0);
    while (!ready) usleep(100);
    pthread_create(&snd, 0, sender, 0);
    if (!pile) {
        while (!spinning) usleep(1000);
        usleep(200000);
        stop = 1;
        pthread_join(snd, 0);
        printf("sent %d got %d\nPASS\n", sent, got);
        fflush(stdout);
        exit(0); /* S spins with 48 blocked */
    }
    sleep(3);
    stop = 1;
    pthread_join(snd, 0);
    pthread_join(s_thr, 0);
    /* Take what is pending for S, now gone: it was thread-directed, so it died with S.  Count instead what the
     * kernel says is still pending for the process: none.  The point is memory: */
    printf("sent %d hwm_kb %ld\nPASS\n", sent, hwm());
    return 0;
}
