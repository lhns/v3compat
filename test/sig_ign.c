/* sig_ign: what an ignored signal does, which must match native. Prints one line per check and "PASS" last.
 * - eintr: SIGTERM ignored and sent to ourselves during nanosleep and waitpid: neither is interrupted.
 * - blocked: SIGUSR1 blocked and ignored, then raised: it stays pending, and sigtimedwait collects it.
 * - sigchld: SIGCHLD explicitly ignored: children are reaped by the kernel, so waitpid ends with ECHILD.
 * - exec: SIGTERM ignored across an execve of ourselves: the new image still ignores it. */
#define _GNU_SOURCE
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static int bad;
static void check(const char *what, int ok) {
    printf("%s %s\n", what, ok ? "ok" : "FAIL");
    if (!ok) bad = 1;
}

static volatile int stop;
static void *storm(void *a) {
    pid_t self = *(pid_t *)a;
    while (!stop) kill(self, SIGTERM);
    return 0;
}

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "exec-child")) {
        struct sigaction sa;
        sigaction(SIGTERM, 0, &sa);
        printf("%s\n", sa.sa_handler == SIG_IGN ? "child-ignores" : "child-default");
        raise(SIGTERM);
        printf("child-alive\n");
        return 0;
    }
    signal(SIGTERM, SIG_IGN);

    /* eintr */
    pid_t self = getpid();
    pthread_t t;
    if (pthread_create(&t, 0, storm, &self)) return 2;
    struct timespec d = {0, 300000000L};
    int r = nanosleep(&d, 0);
    check("eintr nanosleep", r == 0);
    pid_t c = fork();
    if (c == 0) { struct timespec h = {0, 200000000L}; nanosleep(&h, 0); _exit(7); }
    int st;
    r = waitpid(c, &st, 0);
    check("eintr waitpid", r == c && WIFEXITED(st) && WEXITSTATUS(st) == 7);
    stop = 1;
    pthread_join(t, 0);

    /* blocked */
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, SIGUSR1);
    sigprocmask(SIG_BLOCK, &s, 0);
    signal(SIGUSR1, SIG_IGN);
    raise(SIGUSR1);
    sigset_t p;
    sigpending(&p);
    check("blocked pending", sigismember(&p, SIGUSR1));
    struct timespec one = {1, 0};
    check("blocked sigtimedwait", sigtimedwait(&s, 0, &one) == SIGUSR1);
    sigprocmask(SIG_UNBLOCK, &s, 0);

    /* sigchld */
    signal(SIGCHLD, SIG_IGN);
    c = fork();
    if (c == 0) _exit(0);
    errno = 0;
    r = waitpid(c, &st, 0);
    check("sigchld reaped", r == -1 && errno == ECHILD);
    signal(SIGCHLD, SIG_DFL);

    /* exec */
    fflush(stdout);
    c = fork();
    if (c == 0) { execl("/proc/self/exe", argv[0], "exec-child", (char *)0); _exit(127); }
    r = waitpid(c, &st, 0);
    check("exec ignored", r == c && WIFEXITED(st) && WEXITSTATUS(st) == 0);

    printf("%s\n", bad ? "FAILED" : "PASS");
    return bad;
}
