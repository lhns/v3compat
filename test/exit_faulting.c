// exit_faulting KIND [THREADS] [MS]: THREADS threads fault over and over (KIND ill: ud2; fpe: idiv by zero), each fault
// skipped by the app's handler, while main _exits with 3 after MS ms. A fault taken during the exit's synch must not
// keep it from ending the process: it exits 3, natively and under DynamoRIO.
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <ucontext.h>
#include <unistd.h>

static volatile int zero;

static void skip(int sig, siginfo_t *si, void *uc_) {
    (void)sig; (void)si;
    ucontext_t *uc = uc_;
    uc->uc_mcontext.gregs[REG_RIP] += 2; /* ud2 and idivl %reg are 2 bytes each */
}

static void *ill(void *arg) {
    (void)arg;
    for (;;) __asm__ volatile("ud2");
    return 0;
}

static void *fpe(void *arg) {
    (void)arg;
    for (;;) {
        int q, z = zero;
        __asm__ volatile("cltd; idivl %2" : "=a"(q) : "a"(7), "c"(z) : "edx"); /* f7 f9 */
        (void)q;
    }
    return 0;
}

int main(int argc, char **argv) {
    const char *kind = argc > 1 ? argv[1] : "ill";
    int n = argc > 2 ? atoi(argv[2]) : 8;
    long ms = argc > 3 ? atol(argv[3]) : 200;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = skip;
    sa.sa_flags = SA_SIGINFO;
    if (sigaction(SIGILL, &sa, 0) || sigaction(SIGFPE, &sa, 0)) return 2;
    pthread_t t;
    for (int i = 0; i < n; i++)
        if (pthread_create(&t, 0, strcmp(kind, "fpe") ? ill : fpe, 0)) return 2;
    struct timespec d = {ms / 1000, (ms % 1000) * 1000000L};
    nanosleep(&d, 0);
    _exit(3);
}
