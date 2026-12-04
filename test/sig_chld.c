/* sig_chld: SIGCHLD's flags, which must match native. Prints one line per check and PASS or FAILED last.
 * - dfl-nocldwait: SIG_DFL with SA_NOCLDWAIT: the kernel reaps the child, waitpid ends with ECHILD.
 * - handler-nocldwait: a handler with SA_NOCLDWAIT: it runs for the exit, and waitpid ends with ECHILD.
 * - handler-nocldstop: a handler with SA_NOCLDSTOP: a child's stop and continue send nothing, its exit does.
 * - handler: a handler without flags: the stop, the continue and the exit each send one. */
#define _GNU_SOURCE
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile int hits;
static void on_chld(int s) { (void)s; hits++; }
static int bad;

static void ms(int n) {
    struct timespec t = {0, n * 1000000L};
    while (nanosleep(&t, &t) != 0 && errno == EINTR)
        ;
}

static void set(void (*h)(int), int flags) {
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = h;
    sa.sa_flags = flags | SA_RESTART;
    sigaction(SIGCHLD, &sa, 0);
}

static void check(const char *what, int ok, int h) {
    printf("%s %s (handler ran %d)\n", what, ok ? "ok" : "FAIL", h);
    if (!ok) bad = 1;
}

/* A child that exits at once; waitpid's result. */
static int exit_child(void) {
    pid_t p = fork();
    if (p == 0) _exit(3);
    ms(50);
    int st;
    pid_t w = waitpid(p, &st, 0);
    return w == p ? 0 : -errno;
}

/* A child that stops, is continued, then exits; the handler's count. */
static int stop_child(void) {
    hits = 0;
    pid_t p = fork();
    if (p == 0) {
        raise(SIGSTOP);
        ms(30); /* apart from the continue's SIGCHLD, which would otherwise merge with the exit's */
        _exit(0);
    }
    int st;
    waitpid(p, &st, WUNTRACED);
    ms(50);
    kill(p, SIGCONT);
    ms(50);
    waitpid(p, &st, 0);
    ms(50);
    return hits;
}

int main(void) {
    set(SIG_DFL, SA_NOCLDWAIT);
    hits = 0;
    check("dfl-nocldwait", exit_child() == -ECHILD, hits);
    set(on_chld, SA_NOCLDWAIT);
    hits = 0;
    int r = exit_child();
    check("handler-nocldwait", r == -ECHILD && hits == 1, hits);
    set(on_chld, SA_NOCLDSTOP);
    int h = stop_child();
    check("handler-nocldstop", h == 1, h);
    set(on_chld, 0);
    h = stop_child();
    check("handler", h == 3, h);
    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
