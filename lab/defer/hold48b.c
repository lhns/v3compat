/* hold48 MODE: the app's signal 48 (DynamoRIO's suspend signal) sent to one thread, S, as fast as possible.
 *   mask, jmp: S's handler counts the flood (bursts of 2000, 20 ms apart); at 5000 it leaves with 48 blocked, by its sigreturn's mask (mask) or
 *         by siglongjmp to a mask that blocks it (jmp).  The sender stops 200 ms later; S spins in pure compute
 *         with the rest pending, and main exits the process, which must suspend S.  Natively exits at once.
 *   pile: S blocks 48 from the start and sleeps; a sender floods it for 3 s (natively the kernel queues up to
 *         RLIMIT_SIGPENDING, then EAGAIN).  Prints sent and VmHWM (kB): the memory bound.
 * Prints PASS and exits 0 when it gets to the end. */
#define _GNU_SOURCE
#include <pthread.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

static volatile int got, stop, left, ready, jmp;
static sigjmp_buf env;
static pthread_t s_thr;
static void on_sig(int s, siginfo_t *si, void *uc) {
    (void)s; (void)si;
    if (++got == 5000) {
        left = 1;
        if (jmp) siglongjmp(env, 1);
        sigaddset(&((ucontext_t *)uc)->uc_sigmask, 48);
    }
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
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0);
    if (sigsetjmp(env, 1) == 0) { /* saved with 48 blocked */
        pthread_sigmask(SIG_UNBLOCK, &m, 0);
        ready = 1;
        while (!left) ;
    }
    volatile unsigned long x = 0;
    for (;;) x++; /* 48 blocked from here */
    return 0;
}
static void *pile_s(void *a) {
    (void)a;
    ready = 1;
    while (!stop) usleep(1000);
    return 0;
}
static int sent, burst;
static void *sender(void *a) {
    (void)a;
    while (!stop) {
        union sigval v = {.sival_int = sent};
        if (pthread_sigqueue(s_thr, 48, v) == 0) sent++;
        else sched_yield();
        if (burst && sent % 2000 == 0) usleep(20000);
    }
    return 0;
}
int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "mask";
    int pile = !strcmp(mode, "pile");
    jmp = !strcmp(mode, "jmp");
    burst = !pile; /* bursts of 2000, 20 ms apart: S's backlog passes 256 and drains, so S gets to 5000 */
    struct sigaction sa = {0};
    sa.sa_sigaction = on_sig;
    sa.sa_flags = SA_RESTART | SA_SIGINFO;
    sigaction(48, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0); /* main and the sender never take it */
    pthread_t snd;
    pthread_create(&s_thr, 0, pile ? pile_s : spin_s, 0);
    while (!ready) usleep(100);
    pthread_create(&snd, 0, sender, 0);
    if (!pile) {
        while (!left) usleep(1000);
        usleep(200000);
        stop = 1;
        pthread_join(snd, 0);
        printf("sent %d got %d\nPASS\n", sent, got);
        fflush(stdout);
        exit(0); /* S spins with 48 blocked and pending */
    }
    sleep(3);
    stop = 1;
    pthread_join(snd, 0);
    pthread_join(s_thr, 0);
    printf("sent %d hwm_kb %ld\nPASS\n", sent, hwm());
    return 0;
}
