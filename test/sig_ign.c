/* sig_ign: what an ignored signal does, which must match native. Prints one line per check and "PASS" last.
 * - eintr: SIGTERM ignored and sent to ourselves during nanosleep and waitpid: neither is interrupted.
 * - blocked: SIGUSR1 blocked and ignored, then raised: it stays pending, and sigtimedwait collects it.
 * - sigchld: SIGCHLD explicitly ignored: children are reaped by the kernel, so waitpid ends with ECHILD.
 * - blocked-later: SIGUSR2 ignored and blocked, SIGCHLD at its default and blocked: raised, a handler set before
 *   the unblock runs. With the argument signalfd, first a signalfd must read it too: DynamoRIO's signalfd emulation
 *   does not see a signal the kernel keeps pending (docs/plan.md, Open items), so ctest leaves that check out.
 *   With signalfd, read-*: a signal read from a signalfd is consumed, no handler runs for it once unblocked;
 *   unread-*: one a signalfd could read but nobody does still runs the handler once unblocked, the fd open or
 *   closed first; fd-open-*: an open signalfd changes neither eintr nor exec ignored (SIGTERM blocked there);
 *   other-thread-*: a process-directed signal sent before any signalfd exists is read by another thread's;
 *   siginfo-*: a sigqueue'd signal's code, pid and value reach the signalfd as sent.
 * - exec: SIGTERM ignored across an execve of ourselves: the new image still ignores it. */
#define _GNU_SOURCE
#include <errno.h>
#include <poll.h>
#include <pthread.h>
#include <sys/signalfd.h>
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

static volatile int caught, with_signalfd;
static void on_sig(int s) { caught = s; }

static void blocked_later(int sig, void (*action)(int), const char *what) {
    char name[64];
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    sigprocmask(SIG_BLOCK, &s, 0);
    signal(sig, action);
    raise(sig);
    if (with_signalfd) {
        int fd = signalfd(-1, &s, SFD_NONBLOCK);
        struct pollfd p = {fd, POLLIN, 0};
        struct signalfd_siginfo si;
        int got = fd >= 0 && poll(&p, 1, 1000) == 1 && read(fd, &si, sizeof si) == sizeof si && (int)si.ssi_signo == sig;
        snprintf(name, sizeof name, "blocked-%s signalfd", what);
        check(name, got);
        if (fd >= 0) close(fd);
    }
    raise(sig);
    caught = 0;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_sig;
    sigaction(sig, &sa, 0);
    sigprocmask(SIG_UNBLOCK, &s, 0);
    snprintf(name, sizeof name, "blocked-%s handler", what);
    check(name, caught == sig);
    signal(sig, SIG_DFL);
}

/* A signal read from a signalfd is consumed: a handler set before the unblock does not run for it. */
static void read_consumes(int sig, void (*action)(int), const char *what) {
    char name[64];
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    sigprocmask(SIG_BLOCK, &s, 0);
    signal(sig, action);
    raise(sig);
    int fd = signalfd(-1, &s, SFD_NONBLOCK);
    struct pollfd p = {fd, POLLIN, 0};
    struct signalfd_siginfo si;
    int got = fd >= 0 && poll(&p, 1, 1000) == 1 && read(fd, &si, sizeof si) == sizeof si && (int)si.ssi_signo == sig;
    caught = 0;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_sig;
    sigaction(sig, &sa, 0);
    sigprocmask(SIG_UNBLOCK, &s, 0);
    snprintf(name, sizeof name, "read-%s consumed", what);
    check(name, got && caught == 0);
    if (fd >= 0) close(fd);
    signal(sig, SIG_DFL);
}

/* A signal a signalfd could read but nobody reads stays pending: the handler set before the unblock runs. */
static void unread(int sig, void (*action)(int), const char *what, int close_first) {
    char name[64];
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    sigprocmask(SIG_BLOCK, &s, 0);
    signal(sig, action);
    int fd = signalfd(-1, &s, SFD_NONBLOCK);
    raise(sig);
    if (close_first && fd >= 0) close(fd);
    caught = 0;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = on_sig;
    sigaction(sig, &sa, 0);
    sigprocmask(SIG_UNBLOCK, &s, 0);
    snprintf(name, sizeof name, "unread-%s%s handler", what, close_first ? " closed" : "");
    check(name, fd >= 0 && caught == sig);
    if (!close_first && fd >= 0) close(fd);
    signal(sig, SIG_DFL);
}

/* A process-directed signal sent while every thread blocks it, before any signalfd exists, is read from a signalfd
 * another thread creates. */
static int other_sig;
static void *other_reader(void *a) {
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, other_sig);
    int fd = signalfd(-1, &s, SFD_NONBLOCK);
    struct pollfd p = {fd, POLLIN, 0};
    struct signalfd_siginfo si;
    *(int *)a = fd >= 0 && poll(&p, 1, 1000) == 1 && read(fd, &si, sizeof si) == sizeof si && (int)si.ssi_signo == other_sig;
    if (fd >= 0) close(fd);
    return 0;
}
static void other_thread(int sig, void (*action)(int), const char *what) {
    char name[64];
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    sigprocmask(SIG_BLOCK, &s, 0); /* inherited by the reader */
    signal(sig, action);
    kill(getpid(), sig);
    other_sig = sig;
    int got = 0;
    pthread_t t;
    if (pthread_create(&t, 0, other_reader, &got) == 0) pthread_join(t, 0);
    snprintf(name, sizeof name, "other-thread-%s signalfd", what);
    check(name, got);
    signal(sig, SIG_IGN); /* drop it if the reader did not take it */
    sigprocmask(SIG_UNBLOCK, &s, 0);
    signal(sig, SIG_DFL);
}

/* sigqueue'd while blocked, before the signalfd exists: the fields read are the ones sent. */
static void siginfo_kept(int sig, void (*action)(int), const char *what) {
    char name[64];
    sigset_t s;
    sigemptyset(&s);
    sigaddset(&s, sig);
    sigprocmask(SIG_BLOCK, &s, 0);
    signal(sig, action);
    union sigval v;
    v.sival_int = 4242;
    sigqueue(getpid(), sig, v);
    int fd = signalfd(-1, &s, SFD_NONBLOCK);
    struct pollfd p = {fd, POLLIN, 0};
    struct signalfd_siginfo si;
    int got = fd >= 0 && poll(&p, 1, 1000) == 1 && read(fd, &si, sizeof si) == sizeof si;
    snprintf(name, sizeof name, "siginfo-%s fields", what);
    check(name, got && (int)si.ssi_signo == sig && si.ssi_code == SI_QUEUE && (pid_t)si.ssi_pid == getpid() &&
                    si.ssi_uid == getuid() && si.ssi_int == 4242);
    if (fd >= 0) close(fd);
    signal(sig, SIG_IGN);
    sigprocmask(SIG_UNBLOCK, &s, 0);
    signal(sig, SIG_DFL);
}

int main(int argc, char **argv) {
    with_signalfd = argc > 1 && !strcmp(argv[1], "signalfd");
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

    /* blocked-later: SIGUSR2 ignored and blocked, then raised: a signalfd reads it; raised again, a handler set
     * before the unblock runs. SIGCHLD at its default, the same way. */
    blocked_later(SIGUSR2, SIG_IGN, "ign");
    blocked_later(SIGCHLD, SIG_DFL, "dfl-sigchld");
    if (with_signalfd) {
        read_consumes(SIGUSR2, SIG_IGN, "ign");
        read_consumes(SIGCHLD, SIG_DFL, "dfl-sigchld");
    }

    if (with_signalfd) {
        unread(SIGUSR2, SIG_IGN, "ign", 0);
        unread(SIGUSR2, SIG_IGN, "ign", 1);
        unread(SIGCHLD, SIG_DFL, "dfl-sigchld", 0);
        unread(SIGCHLD, SIG_DFL, "dfl-sigchld", 1);
        other_thread(SIGUSR2, SIG_IGN, "ign");
        other_thread(SIGCHLD, SIG_DFL, "dfl-sigchld");
        siginfo_kept(SIGUSR2, SIG_IGN, "ign");
        siginfo_kept(SIGCHLD, SIG_DFL, "dfl-sigchld");
        /* fd-open eintr: SIGTERM ignored, unblocked, a signalfd on it open. */
        sigset_t ts;
        sigemptyset(&ts);
        sigaddset(&ts, SIGTERM);
        int fd = signalfd(-1, &ts, SFD_NONBLOCK);
        stop = 0;
        if (pthread_create(&t, 0, storm, &self)) return 2;
        r = nanosleep(&d, 0);
        check("fd-open eintr nanosleep", fd >= 0 && r == 0);
        stop = 1;
        pthread_join(t, 0);
        /* fd-open exec: SIGTERM ignored and blocked, the signalfd open: the new image still ignores it. */
        sigprocmask(SIG_BLOCK, &ts, 0);
        fflush(stdout);
        c = fork();
        if (c == 0) { execl("/proc/self/exe", argv[0], "exec-child", (char *)0); _exit(127); }
        r = waitpid(c, &st, 0);
        check("fd-open exec ignored", r == c && WIFEXITED(st) && WEXITSTATUS(st) == 0);
        sigprocmask(SIG_UNBLOCK, &ts, 0);
        if (fd >= 0) close(fd);
    }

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
