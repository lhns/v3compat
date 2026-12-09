/* hold48 [MODE]: the app's signal 48 (DynamoRIO's suspend signal, ADR 0013) sent to one thread, S, as fast as possible.
 *   pile (default): S blocks 48 and sleeps; a sender floods it for 3 s. Natively the kernel queues up to RLIMIT_SIGPENDING,
 *         then refuses with EAGAIN. Under DR we hold the app's 48s ourselves, so the fork caps them at that limit (#76).
 *         FAIL when the peak RSS (VmHWM) exceeds 256 MB plus 4 KB per allowed signal (base: 1.5-1.9 GB in 3 s).
 *   mask, jmp: S's handler counts the flood; at 5000 it leaves with 48 blocked, by its sigreturn's mask (mask) or by
 *         siglongjmp to a mask that blocks it (jmp). The sender stops 200 ms later; S spins with the rest pending and
 *         main exits the process, which must suspend S. Natively it exits at once. Not registered as ctests: on the
 *         runners the old pin is killed at 60 s (8-10 GB); on ef7c4f0f the client ends in seconds but DynamoRIO alone is still
 *         killed in half the runs (plan.md, "The pin moved on to ef7c4f0f").
 * Prints PASS and exits 0 at the end; FAIL, or HANG from the watchdog after 40 s (exit 3), otherwise. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <sched.h>
#include <setjmp.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

static volatile int got, stop, left, ready, jmp;
static volatile long sent;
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

static long hwm_kb(void) {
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

static void *sender(void *a) {
    (void)a;
    while (!stop) {
        union sigval v = {.sival_int = (int)sent};
        if (pthread_sigqueue(s_thr, 48, v) == 0) sent++;
        else sched_yield();
    }
    return 0;
}

static void *watchdog(void *a) {
    (void)a;
    struct timespec d = {40, 0};
    while (nanosleep(&d, &d) == -1 && errno == EINTR) {}
    printf("HANG sent %ld got %d\n", sent, got);
    fflush(stdout);
    _exit(3);
}

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "pile";
    int pile = !strcmp(mode, "pile");
    jmp = !strcmp(mode, "jmp");
    if (!pile && !jmp && strcmp(mode, "mask")) return 2;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = on_sig;
    sa.sa_flags = SA_RESTART | SA_SIGINFO;
    sigaction(48, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0); /* main, the sender and the watchdog never take it */
    pthread_t snd, w;
    pthread_create(&w, 0, watchdog, 0);
    pthread_create(&s_thr, 0, pile ? pile_s : spin_s, 0);
    while (!ready) usleep(100);
    pthread_create(&snd, 0, sender, 0);
    if (!pile) {
        while (!left) usleep(1000);
        usleep(200000);
        stop = 1;
        pthread_join(snd, 0);
        printf("sent %ld got %d\nPASS\n", sent, got);
        fflush(stdout);
        exit(0); /* S spins with 48 blocked and pending */
    }
    sleep(3);
    stop = 1;
    pthread_join(snd, 0);
    pthread_join(s_thr, 0);
    struct rlimit rl;
    getrlimit(RLIMIT_SIGPENDING, &rl);
    long kb = hwm_kb(), bound = rl.rlim_cur == RLIM_INFINITY ? -1 : 256 * 1024 + (long)rl.rlim_cur * 4;
    int bad = bound >= 0 && kb > bound;
    printf("sent %ld hwm_kb %ld limit %ld bound_kb %ld\n%s\n", sent, kb, rl.rlim_cur == RLIM_INFINITY ? -1L : (long)rl.rlim_cur,
           bound, bad ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(bad);
}
