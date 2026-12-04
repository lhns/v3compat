/* sig_stopcont: a handled SIGUSR1 storm with SIGSTOP and SIGCONT sent to the process in between, from another
 * process, for 2 s; then 10 SIGUSR2, 10 ms apart: all 10 must reach the handler, as natively (no signal left
 * blocked for good). Prints "stopcont ok" or "stopcont FAIL ...". */
#define _GNU_SOURCE
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile int n1, n2;
static void on(int s) { if (s == SIGUSR1) n1++; else n2++; }
static void ms(int n) { struct timespec d = {0, n * 1000000L}; while (nanosleep(&d, &d)) {} }

int main(void) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on;
    sa.sa_flags = SA_RESTART;
    sigaction(SIGUSR1, &sa, 0);
    sigaction(SIGUSR2, &sa, 0);
    pid_t me = getpid(), k = fork();
    if (k == 0) {
        for (int i = 0; i < 2000; i++) {
            kill(me, SIGUSR1);
            if (i % 20 == 10) kill(me, SIGSTOP);
            if (i % 20 == 12) kill(me, SIGCONT);
            ms(1);
        }
        kill(me, SIGCONT);
        ms(50);
        for (int i = 0; i < 10; i++) { kill(me, SIGUSR2); ms(10); }
        _exit(0);
    }
    for (volatile unsigned long i = 0; ; i++) { /* spin in the cache until the sender is done */
        int st;
        if (i % 1000000 == 0 && waitpid(k, &st, WNOHANG) == k) break;
    }
    ms(100);
    if (n2 == 10) printf("stopcont ok (SIGUSR1 %d)\n", n1);
    else printf("stopcont FAIL: SIGUSR2 ran %d of 10 (SIGUSR1 %d)\n", n2, n1);
    return n2 != 10;
}
