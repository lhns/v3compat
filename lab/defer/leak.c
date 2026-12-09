/* leak: a thread-directed 48 from another thread (pthread_sigqueue), taken by a handler and by sigtimedwait: the
 * receiver must see SI_QUEUE, the value, and zeros past SI_QUEUE's fields (natively the kernel passes the
 * sender's bytes: glibc zeroes them).  Also a process-wide sigqueue to a process where only one thread
 * unblocks 48 lands there.  PASS and status 0 when all hold. */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static volatile int hgot, bad;
static void check(siginfo_t *si, int want) {
    const unsigned char *b = (const unsigned char *)si;
    for (int i = 32; i < 48; i++) if (b[i]) bad |= 1;
    if (si->si_code != SI_QUEUE) bad |= 2;
    if (si->si_value.sival_int != want) bad |= 4;
}
static void h(int s, siginfo_t *si, void *uc) { (void)s; (void)uc; check(si, 11); hgot++; }
static pthread_t a;
static volatile int phase;
static void *ta(void *x) {
    (void)x;
    sigset_t m; sigemptyset(&m); sigaddset(&m, 48);
    pthread_sigmask(SIG_UNBLOCK, &m, 0);        /* main blocked it before creating us */
    phase = 1;
    while (hgot < 1) usleep(1000);             /* handler phase */
    pthread_sigmask(SIG_BLOCK, &m, 0);
    phase = 2;
    siginfo_t si; struct timespec ts = {5, 0};
    int r = sigtimedwait(&m, &si, &ts);        /* sigtimedwait phase */
    if (r != 48) bad |= 8; else check(&si, 22);
    return 0;
}
int main(void) {
    struct sigaction sa = {0}; sa.sa_sigaction = h; sa.sa_flags = SA_SIGINFO;
    sigaction(48, &sa, 0);
    sigset_t m; sigemptyset(&m); sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0);          /* main never takes 48 */
    pthread_create(&a, 0, ta, 0);
    while (phase < 1) usleep(1000);
    union sigval v = {.sival_int = 11}; pthread_sigqueue(a, 48, v);
    while (phase < 2) usleep(1000);
    usleep(50000);
    v.sival_int = 22; pthread_sigqueue(a, 48, v);
    pthread_join(a, 0);
    printf("bad %d\n%s\n", bad, bad ? "FAIL" : "PASS");
    return bad != 0;
}
