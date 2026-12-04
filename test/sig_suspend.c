/* sig_suspend WAY: SIGUSR1 is blocked and handled; another thread sends it to this one 20 ms in, while this thread
 * waits with SIGUSR1 unblocked by the wait's own mask: sigsuspend, ppoll, pselect or epoll_pwait. The wait must end
 * (EINTR) with the handler run, within 5 s. Prints "WAY ok" or "WAY FAIL ...". */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/epoll.h>
#include <sys/select.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

static volatile int ran;
static pid_t me;
static void on(int s) { (void)s; ran++; }
static void *send(void *a) {
    (void)a;
    struct timespec d = {0, 20000000L};
    nanosleep(&d, 0);
    syscall(SYS_tgkill, getpid(), me, SIGUSR1);
    return 0;
}

int main(int argc, char **argv) {
    const char *way = argc > 1 ? argv[1] : "sigsuspend";
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on;
    sigaction(SIGUSR1, &sa, 0);
    sigset_t b, empty;
    sigemptyset(&b);
    sigaddset(&b, SIGUSR1);
    sigemptyset(&empty);
    sigprocmask(SIG_BLOCK, &b, 0);
    me = syscall(SYS_gettid);
    pthread_t t;
    pthread_create(&t, 0, send, 0);
    struct timespec ts = {5, 0};
    int r;
    if (!strcmp(way, "sigsuspend"))
        r = sigsuspend(&empty);
    else if (!strcmp(way, "ppoll"))
        r = ppoll(0, 0, &ts, &empty);
    else if (!strcmp(way, "pselect"))
        r = pselect(0, 0, 0, 0, &ts, &empty);
    else {
        int ep = epoll_create1(0);
        struct epoll_event ev;
        r = epoll_pwait(ep, &ev, 1, 5000, &empty);
    }
    int e = errno;
    pthread_join(t, 0);
    if (r == -1 && e == EINTR && ran == 1)
        printf("%s ok\n", way);
    else
        printf("%s FAIL (returned %d, %s, handler ran %d)\n", way, r, strerror(e), ran);
    return 0;
}
