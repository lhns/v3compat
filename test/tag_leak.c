/* tag_leak: a thread-directed 48 from another thread (pthread_sigqueue), taken by a handler and by sigtimedwait. DR tags
 * such a signal's siginfo (bytes 40..47) to tell it from the process's (#77); the receiver must still see SI_QUEUE, the
 * value, and zeros past SI_QUEUE's fields, as natively (glibc zeroes the sender's bytes).
 * PASS and exit 0 when all hold; FAIL (exit 1) or HANG from the watchdog after 20 s (exit 3) otherwise. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static volatile int hgot, bad, phase;
static pthread_t a;

static void check(siginfo_t *si, int want) {
    const unsigned char *b = (const unsigned char *)si;
    for (int i = 32; i < 48; i++)
        if (b[i]) bad |= 1;
    if (si->si_code != SI_QUEUE) bad |= 2;
    if (si->si_value.sival_int != want) bad |= 4;
}

static void h(int s, siginfo_t *si, void *uc) { (void)s; (void)uc; check(si, 11); hgot++; }

static void *ta(void *x) {
    (void)x;
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_UNBLOCK, &m, 0); /* main blocked it before creating us */
    phase = 1;
    while (hgot < 1) usleep(1000); /* handler phase */
    pthread_sigmask(SIG_BLOCK, &m, 0);
    phase = 2;
    siginfo_t si;
    struct timespec ts = {5, 0};
    int r = sigtimedwait(&m, &si, &ts); /* sigtimedwait phase */
    if (r != 48) bad |= 8;
    else check(&si, 22);
    return 0;
}

static void *watchdog(void *x) {
    (void)x;
    struct timespec d = {20, 0};
    while (nanosleep(&d, &d) == -1 && errno == EINTR) {}
    printf("HANG phase %d bad %d\n", phase, bad);
    fflush(stdout);
    _exit(3);
}

int main(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = h;
    sa.sa_flags = SA_SIGINFO;
    sigaction(48, &sa, 0);
    sigset_t m;
    sigemptyset(&m);
    sigaddset(&m, 48);
    pthread_sigmask(SIG_BLOCK, &m, 0); /* main and the watchdog never take 48 */
    pthread_t w;
    pthread_create(&w, 0, watchdog, 0);
    pthread_create(&a, 0, ta, 0);
    while (phase < 1) usleep(1000);
    union sigval v = {.sival_int = 11};
    pthread_sigqueue(a, 48, v);
    while (phase < 2) usleep(1000);
    usleep(50000);
    v.sival_int = 22;
    pthread_sigqueue(a, 48, v);
    pthread_join(a, 0);
    printf("bad %d\n%s\n", bad, bad ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(bad != 0);
}
