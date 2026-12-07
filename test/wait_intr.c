/* wait_intr [restart]: a thread blocks 48 and sigtimedwaits for it (3 s); another thread sends it SIGUSR1, which has a
 * handler (SA_RESTART with "restart"), 100 times. Natively each wait ends with EINTR after the handler ran
 * (sigtimedwait is never restarted). PASS last. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile int ran, in_wait, bad;
static volatile pid_t wtid;
static void on_usr1(int s) { (void)s; ran++; }

static void *waiter(void *a) {
    (void)a;
    sigset_t set;
    sigemptyset(&set);
    sigaddset(&set, 48);
    pthread_sigmask(SIG_BLOCK, &set, 0);
    wtid = syscall(SYS_gettid);
    for (int i = 0; i < 100 && !bad; i++) {
        int before = ran;
        struct timespec ts = {3, 0};
        __atomic_store_n(&in_wait, i + 1, __ATOMIC_SEQ_CST);
        int got = sigtimedwait(&set, 0, &ts);
        int e = errno;
        if (got != -1 || e != EINTR || ran != before + 1) {
            printf("FAIL wait %d got %d errno %d handler ran %d\n", i, got, e, ran - before);
            bad = 1;
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    struct sigaction sa;
    memset(&sa, 0, sizeof(sa));
    sa.sa_handler = on_usr1;
    if (argc > 1 && !strcmp(argv[1], "restart"))
        sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, 0);
    pthread_t w;
    pthread_create(&w, 0, waiter, 0);
    for (int i = 0; i < 100 && !bad; i++) {
        while (__atomic_load_n(&in_wait, __ATOMIC_SEQ_CST) != i + 1 && !bad)
            sched_yield();
        usleep(20000); /* asleep in the wait */
        syscall(SYS_tgkill, getpid(), wtid, SIGUSR1);
    }
    pthread_join(w, 0);
    printf("%s\n", bad ? "FAIL" : "PASS");
    return bad;
}
