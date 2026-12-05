/* sig_sfdclose: a signalfd of {SIGUSR1, SIGALRM} (SIGALRM is one DynamoRIO cannot make the kernel hold, so the signalfd is
 * emulated with a pipe and SIGUSR1 stays unheld while it is open) is closed; then another thread sigtimedwaits for SIGUSR1
 * (blocked in all threads) and the main thread sends it to the process. The kernel holds it for the app again after the
 * close, so the waiter gets it. Prints "PASS"; exit 1 if the wait timed out (3 s). */
#define _GNU_SOURCE
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <sys/signalfd.h>
#include <time.h>
#include <unistd.h>

static volatile int waiting, result = -1;
static sigset_t waitset;
static void *waiter(void *a) {
    (void)a;
    siginfo_t si;
    struct timespec to = {3, 0};
    __atomic_store_n(&waiting, 1, __ATOMIC_SEQ_CST);
    result = sigtimedwait(&waitset, &si, &to);
    return 0;
}

int main(void) {
    sigset_t both;
    sigemptyset(&both);
    sigaddset(&both, SIGUSR1);
    sigaddset(&both, SIGALRM);
    sigemptyset(&waitset);
    sigaddset(&waitset, SIGUSR1);
    pthread_sigmask(SIG_BLOCK, &both, 0);
    int fd = signalfd(-1, &both, 0);
    if (fd < 0) { perror("signalfd"); return 2; }
    close(fd);
    struct timespec ts = {0, 50000000};
    nanosleep(&ts, 0);
    pthread_t t;
    pthread_create(&t, 0, waiter, 0);
    while (!__atomic_load_n(&waiting, __ATOMIC_SEQ_CST)) nanosleep(&ts, 0);
    nanosleep(&ts, 0);
    kill(getpid(), SIGUSR1);
    pthread_join(t, 0);
    printf("sigtimedwait returned %d\n%s\n", result, result == SIGUSR1 ? "PASS" : "FAIL");
    return result != SIGUSR1;
}
